# JasimCart: Microservices E-commerce on Amazon EKS

A proof-of-concept e-commerce platform built as **microservices on Amazon EKS** and provisioned
end to end with **Terraform**. It covers application components, databases, containers, networking,
scalability and availability.

```
Browser ──► ALB ──┬─ /              ─► frontend         (nginx)
                  ├─ /api/products  ─► product-service  (FastAPI)  ─► RDS PostgreSQL (Multi-AZ)
                  ├─ /api/cart      ─► cart-service     (Node.js)  ─► ElastiCache Redis (Multi-AZ)
                  └─ /api/orders    ─► order-service    (FastAPI)  ─► RDS PostgreSQL
                                          └── calls product-service + cart-service (checkout saga)
```

![JasimCart architecture on AWS](docs/diagrams/architecture.png)

Full design rationale: **[docs/architecture.md](docs/architecture.md)**

## Deliverables

| Deliverable | Location |
|---|---|
| Architecture diagram (AWS, 3 AZs) | [`docs/diagrams/architecture.png`](docs/diagrams/architecture.png) ([SVG](docs/diagrams/architecture.svg)) |
| Checkout saga and delivery pipeline diagrams | [`docs/diagrams/checkout-sequence.png`](docs/diagrams/checkout-sequence.png), [`docs/diagrams/delivery-pipeline.png`](docs/diagrams/delivery-pipeline.png) |
| Short PDF summary (5 pages) | [`docs/report/JasimCart-EKS-POC-Summary.pdf`](docs/report/JasimCart-EKS-POC-Summary.pdf) |
| Full PDF report (28 pages): approach, architecture, implementation, decisions, screenshots | [`docs/report/JasimCart-EKS-POC-Report.pdf`](docs/report/JasimCart-EKS-POC-Report.pdf) |
| POC screenshots: live storefront and infrastructure evidence | [`docs/screenshots/`](docs/screenshots/) |
| Infrastructure provisioning | [`terraform/`](terraform/) (102 resources) |
| Application deployment | [`k8s/`](k8s/), [`scripts/`](scripts/), [`Makefile`](Makefile) |

## Highlights

| Area | What's implemented |
|---|---|
| **IaC** | Modular Terraform (network, eks, k8s-addons, ecr, rds, elasticache), S3 remote state with native locking |
| **Compute** | EKS 1.35, managed node group (AL2023) across 3 AZs, EKS access entries, IRSA |
| **Networking** | 3-tier VPC (public / private / isolated DB), ALB Ingress with IP targets, NetworkPolicies (default deny) |
| **Data** | RDS PostgreSQL Multi-AZ (schema per service), ElastiCache Redis with failover and TLS |
| **Scalability** | HPA per service + metrics-server, Cluster Autoscaler, stateless services |
| **Availability** | Multi-AZ everything, hard zone spread (one replica per AZ), PDBs, readiness gates, zero-downtime rolling updates |
| **Security** | Non-root, read-only containers; PSS `restricted`; least-privilege SGs; Secrets Manager; immutable ECR tags with scanning |
| **CI/CD** | GitHub Actions: Terraform fmt/validate, lint, kubeconform, image builds; OIDC-based deploy workflow |
| **Local dev** | `docker compose up` runs the whole stack |

## Repository layout

```
.
├── services/                 # Microservices (each has its own Dockerfile)
│   ├── frontend/             #   nginx + static storefront
│   ├── product-service/      #   Python/FastAPI - catalog & stock
│   ├── cart-service/         #   Node/Express  - cart in Redis
│   └── order-service/        #   Python/FastAPI - checkout & orders
├── terraform/
│   ├── bootstrap/            # Remote-state S3 bucket (one-time)
│   ├── modules/              # Reusable modules
│   └── environments/dev/     # Environment composition
├── k8s/
│   ├── base/                 # Deployments, Services, HPAs, PDBs, Ingress, NetworkPolicies
│   └── overlays/dev/         # Environment overlay (kustomize)
├── scripts/                  # bootstrap / build-push / deploy / destroy
├── .github/workflows/        # CI + deploy
├── docs/architecture.md
├── docker-compose.yml
└── Makefile
```

## Prerequisites

* AWS account and credentials in your shell (`aws sts get-caller-identity` works)
* Terraform >= 1.10, AWS CLI v2, kubectl, Docker with buildx

```bash
brew install terraform awscli kubectl
brew install --cask docker   # or Docker Desktop / OrbStack / Colima
```

## Run locally (no AWS needed)

```bash
make local-up      # http://localhost:8080
make test-local    # end-to-end smoke test
make local-down
```

## Deploy to AWS

```bash
# 0. credentials (never commit these)
export AWS_REGION=us-west-2
export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=... AWS_SESSION_TOKEN=...

# 1. one-time: remote state bucket + backend.hcl
make bootstrap

# 2. infrastructure (~20 min: EKS, RDS Multi-AZ, ElastiCache)
make init
make plan
make apply

# 3. build images, push to ECR, deploy workloads
make build
make deploy        # prints the ALB URL at the end
make test          # 27-check end-to-end smoke test through the ALB
```

Useful commands:

```bash
make kubeconfig
kubectl -n ecommerce get pods,hpa,pdb,ingress -o wide
kubectl -n ecommerce get pods -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeName,ZONE:.metadata.labels.topology\\.kubernetes\\.io/zone
make url
```

### Demo scenarios

```bash
URL=$(make -s url)

# API
curl $URL/api/products
curl -X POST $URL/api/cart/demo/items -H 'content-type: application/json' -d '{"productId":1,"quantity":2}'
curl -X POST $URL/api/orders -H 'content-type: application/json' -d '{"user_id":"demo"}'

# Autoscaling: generate load, then watch the HPA add pods (and Cluster Autoscaler add nodes)
kubectl -n ecommerce run load --rm -it --image=busybox:1.36 --restart=Never -- \
  sh -c 'while true; do wget -q -O- http://product-service:8080/api/products >/dev/null; done'
kubectl -n ecommerce get hpa -w

# Self-healing / availability: kill pods and watch them come back while the site stays up
kubectl -n ecommerce delete pod -l app=product-service --wait=false
```

> The load-generator pod is blocked by the default-deny NetworkPolicy. To run it, label it `app=order-service`
> (`--labels=app=order-service`) or target the ALB URL from your laptop instead.

### Tear down (do this when you're done: it stops the billing)

```bash
make destroy
```

## Cost (us-west-2, approximate)

| Resource | ~USD / month |
|---|---|
| EKS control plane | 73 |
| 3 × t3.medium nodes | 90 |
| NAT Gateway (single) | 33 + data |
| ALB | 18 + LCU |
| RDS db.t4g.micro Multi-AZ | 25 |
| ElastiCache 2 × cache.t4g.micro | 23 |
| **Total** | **≈ $260 / month (≈ $0.36 / hour)** |

Cheaper settings for a demo: `node_capacity_type = "SPOT"`, `db_multi_az = false`, `redis_num_nodes = 1`.

## Security notes

* No credentials are stored in this repo. `.gitignore` excludes state, `backend.hcl`, `.env` and key files.
* Set `eks_public_access_cidrs` to your own IP before applying.
* CI/CD uses GitHub OIDC to assume an IAM role. No static keys are kept in GitHub secrets.

## License

MIT
