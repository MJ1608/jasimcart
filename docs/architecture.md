# Architecture & Design Decisions

## 1. High-level view

![JasimCart architecture on AWS](diagrams/architecture.png)

See also the [customer flow](diagrams/customer-flow.png) ([interactive version](customer-flow.html)), the [checkout saga sequence](diagrams/checkout-sequence.png) and the [delivery pipeline](diagrams/delivery-pipeline.png). A simplified Mermaid version of the main diagram follows.

```mermaid
flowchart TB
    user([Customer browser]) -->|HTTP :80| alb

    subgraph aws[AWS Region us-west-2]
      subgraph vpc[VPC 10.0.0.0/16 - 3 AZs]
        subgraph pub[Public subnets]
          alb[Application Load Balancer<br/>managed by AWS LB Controller]
          nat[NAT Gateway]
        end

        subgraph priv[Private subnets - EKS managed node group]
          fe[frontend<br/>nginx]
          ps[product-service<br/>FastAPI]
          cs[cart-service<br/>Node.js]
          os[order-service<br/>FastAPI]
        end

        subgraph data[Isolated database subnets]
          rds[(RDS PostgreSQL<br/>Multi-AZ)]
          redis[(ElastiCache Redis<br/>primary + replica)]
        end
      end
      ecr[(Amazon ECR)]
      sm[Secrets Manager]
    end

    alb -->|/| fe
    alb -->|/api/products| ps
    alb -->|/api/cart| cs
    alb -->|/api/orders| os
    os -->|price + reserve stock| ps
    os -->|read / clear cart| cs
    ps -->|schema: catalog| rds
    os -->|schema: orders| rds
    cs -->|TLS| redis
    priv -.->|image pull| nat -.-> ecr
```

## 2. Application components

| Service | Stack | Data store | Responsibility |
|---|---|---|---|
| `frontend` | nginx (unprivileged) + vanilla JS | – | Static storefront UI |
| `product-service` | Python 3.12 / FastAPI | PostgreSQL `catalog` schema | Catalog, atomic stock reserve/release |
| `cart-service` | Node 22 / Express | Redis hash per user, 7-day TTL | Shopping cart |
| `order-service` | Python 3.12 / FastAPI | PostgreSQL `orders` schema | Checkout orchestration, order history |

**Checkout saga.** `order-service` reads the cart, then for each line fetches the price and calls
`POST /reserve` on `product-service` (a single conditional `UPDATE ... WHERE stock >= n`, so it can't oversell).
If any step fails, the stock that was already reserved is handed back with `/release`. Only after the order is
written does it clear the cart. Services never read each other's tables. They only talk to each other over HTTP.

**Polyglot persistence.** Relational, transactional data (products, orders) goes to PostgreSQL. Short-lived,
high-churn cart state goes to Redis.

**Schema-per-service.** Both Python services share one RDS instance to keep cost down, but each owns its
own schema. Moving to a separate database per service later only means changing the `DATABASE_URL`.

## 3. Containers

* Small official base images; multi-stage build for Node.
* Every container runs **non-root** with a **read-only root filesystem**, drops **all Linux capabilities**
  and uses the `RuntimeDefault` seccomp profile. The namespace enforces the Pod Security Standard **`restricted`**.
* ECR repos use **immutable tags** (git SHA), **scan on push** and a lifecycle policy that keeps the last 20 images.
* Images are built for `linux/amd64` so builds on Apple Silicon run on x86 nodes.

## 4. Networking

| Layer | Design |
|---|---|
| VPC | /16 across **3 AZs** with three subnet tiers |
| Public /24s | ALB and NAT gateway(s) only |
| Private /19s | EKS nodes and pods. Big because the VPC CNI gives every pod a real VPC IP |
| Database /24s | RDS and ElastiCache. **No route to the internet** |
| Ingress | AWS Load Balancer Controller → ALB with `target-type: ip` (straight to pod IPs, no NodePort hop), path-based routing |
| Security groups | RDS (5432) and Redis (6379) accept traffic **only from the EKS node/cluster security groups** |
| NetworkPolicies | Default-deny ingress; allow ALB subnets → HTTP pods, frontend/order-service → product/cart, frontend → order-service. Enforced by the VPC CNI eBPF agent |
| Encryption | Redis in-transit TLS (`rediss://`), Postgres `sslmode=require`, at rest on RDS, ElastiCache, S3 state and EBS |
| EKS API | Public endpoint restricted by CIDR (`eks_public_access_cidrs`) plus a private endpoint for nodes |

## 5. Scalability

| Level | Mechanism |
|---|---|
| Pods | **HorizontalPodAutoscaler** per service (CPU 70 %, 2 → 10 replicas), fed by **metrics-server** |
| Nodes | **Cluster Autoscaler** (IRSA) scales the managed node group from 2 to 6 when pods are pending |
| Stateless services | Session and cart state lives in Redis, so any replica can serve any request |
| Database | RDS storage autoscaling (20 → 100 GB). Read replicas can be added for the catalog |
| Cache | ElastiCache replication group (more replicas or cluster mode for sharding) |

## 6. Availability

* **Multi-AZ everywhere**: subnets, node group, RDS synchronous standby, Redis primary/replica with automatic failover.
* **Topology spread constraints**: a hard zone spread (`whenUnsatisfiable: DoNotSchedule` with `matchLabelKeys: [pod-template-hash]`)
  keeps one replica per AZ even during rollouts, plus a soft spread across nodes.
* **Keep-alive tuning**: the app's keep-alive (75 s) is longer than the ALB idle timeout (60 s), so the ALB never reuses a socket the app has closed (this removed rollout 502s).
* **PodDisruptionBudgets** (`minAvailable: 1`) keep a replica up during node upgrades and scale-down.
* **Zero-downtime rollouts**: `maxUnavailable: 0`, readiness probes on real dependencies (`/readyz` checks the DB/Redis),
  ALB **pod readiness gates**, a `preStop` sleep and a short deregistration delay.
* **Startup, liveness and readiness probes** are separate, so a slow start isn't killed and a lost DB connection
  takes the pod out of the load balancer without restarting it.
* RDS automated backups (7 days). Terraform state is versioned in S3.

> POC trade-off: one NAT gateway (`single_nat_gateway = true`). For production, set it to `false` so each AZ
> has its own NAT and losing one AZ can't cut egress for the others.

## 7. Security & IAM

* **IRSA**: the LB Controller and Cluster Autoscaler each get their own least-privilege IAM role.
  The app pods don't call AWS APIs, so they get no role and no ServiceAccount token (`automountServiceAccountToken: false`).
* **EKS access entries** (`authentication_mode = API`) instead of the legacy `aws-auth` ConfigMap.
* The DB password is generated by Terraform, stored in **Secrets Manager**, and passed to pods as a Kubernetes Secret.
* CI/CD authenticates with **GitHub OIDC**. There are no long-lived AWS keys in the repo or in GitHub secrets.
* EKS control-plane audit, API and authenticator logs go to CloudWatch.

## 8. Infrastructure as code layout

```
terraform/
├── bootstrap/            # S3 bucket for remote state (native S3 locking, TF >= 1.10)
├── modules/
│   ├── network/          # VPC, subnets, NAT, discovery tags
│   ├── eks/              # Cluster, managed node group, core add-ons
│   ├── k8s-addons/       # Helm: AWS LB Controller, metrics-server, Cluster Autoscaler (+ IRSA)
│   ├── ecr/              # One repo per microservice
│   ├── rds/              # PostgreSQL + SG + Secrets Manager
│   └── elasticache/      # Redis replication group + SG
└── environments/
    └── dev/              # Composes the modules; add staging/prod as sibling folders
```

Terraform owns **infrastructure plus the per-environment config only it knows** (namespace, DB secret,
Redis endpoint). **Kustomize** owns the workloads, so app deploys don't need a Terraform run.

## 9. Production hardening (next steps)

* HTTPS: ACM certificate and Route 53 record on the ingress (annotations are already in `ingress.yaml`), plus AWS WAF.
* External Secrets Operator to sync from Secrets Manager instead of a Terraform-managed Secret; RDS IAM auth.
* Observability: CloudWatch Container Insights or Prometheus/Grafana, OpenTelemetry tracing across the saga.
* GitOps with Argo CD; progressive delivery with Argo Rollouts.
* Karpenter instead of Cluster Autoscaler for faster, bin-packed node provisioning.
* Transactional outbox and a message bus (SQS/SNS or MSK) for order events, instead of synchronous compensation.
