locals {
  name     = "${var.project}-${var.environment}"
  azs      = slice(data.aws_availability_zones.available.names, 0, 3)
  services = ["frontend", "product-service", "cart-service", "order-service"]

  # Anything inside the cluster (nodes + pods share these SGs with VPC CNI)
  eks_security_groups = {
    nodes   = module.eks.node_security_group_id
    cluster = module.eks.cluster_primary_security_group_id
  }
}

data "aws_availability_zones" "available" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

# ------------------------------------------------------------------ network
module "network" {
  source = "../../modules/network"

  name               = local.name
  vpc_cidr           = var.vpc_cidr
  azs                = local.azs
  cluster_name       = local.name
  single_nat_gateway = var.single_nat_gateway
}

# ------------------------------------------------------------------ compute
module "eks" {
  source = "../../modules/eks"

  cluster_name        = local.name
  cluster_version     = var.cluster_version
  vpc_id              = module.network.vpc_id
  private_subnet_ids  = module.network.private_subnet_ids
  public_access_cidrs = var.eks_public_access_cidrs

  node_instance_types = var.node_instance_types
  node_capacity_type  = var.node_capacity_type
  node_min_size       = var.node_min_size
  node_max_size       = var.node_max_size
  node_desired_size   = var.node_desired_size
}

module "k8s_addons" {
  source = "../../modules/k8s-addons"

  cluster_name      = module.eks.cluster_name
  oidc_provider_arn = module.eks.oidc_provider_arn
  vpc_id            = module.network.vpc_id
  region            = var.aws_region

  depends_on = [module.eks]
}

# ------------------------------------------------------------------ registry
module "ecr" {
  source = "../../modules/ecr"

  prefix       = var.project
  repositories = local.services
  force_delete = var.environment != "prod"
}

# ------------------------------------------------------------------ data
module "rds" {
  source = "../../modules/rds"

  name                    = local.name
  vpc_id                  = module.network.vpc_id
  db_subnet_group_name    = module.network.database_subnet_group_name
  allowed_security_groups = local.eks_security_groups
  instance_class          = var.db_instance_class
  multi_az                = var.db_multi_az
  deletion_protection     = var.environment == "prod"
}

module "redis" {
  source = "../../modules/elasticache"

  name                    = local.name
  vpc_id                  = module.network.vpc_id
  subnet_ids              = module.network.database_subnet_ids
  allowed_security_groups = local.eks_security_groups
  node_type               = var.redis_node_type
  num_cache_clusters      = var.redis_num_nodes
}

# ------------------------------------------------------------------ app namespace + config
# Terraform owns the namespace and the connection config that only it knows
# (endpoints, generated password). Workloads are deployed separately via kustomize.
resource "kubernetes_namespace_v1" "app" {
  metadata {
    name = var.app_namespace
    labels = {
      "app.kubernetes.io/part-of"               = var.project
      "pod-security.kubernetes.io/enforce"      = "restricted"
      "elbv2.k8s.aws/pod-readiness-gate-inject" = "enabled" # zero-downtime rollouts behind ALB
    }
  }

  depends_on = [module.k8s_addons]
}

resource "kubernetes_secret_v1" "db" {
  metadata {
    name      = "db-credentials"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }
  data = {
    DATABASE_URL = module.rds.connection_url
  }
}

resource "kubernetes_config_map_v1" "app" {
  metadata {
    name      = "app-config"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }
  data = {
    REDIS_URL = "rediss://${module.redis.primary_endpoint}:${module.redis.port}"
  }
}
