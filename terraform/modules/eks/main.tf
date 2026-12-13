module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.37"

  cluster_name    = var.cluster_name
  cluster_version = var.cluster_version

  # Public API endpoint (restricted by CIDR) so you can kubectl from a laptop;
  # nodes talk to the control plane over the private endpoint.
  cluster_endpoint_public_access       = true
  cluster_endpoint_public_access_cidrs = var.public_access_cidrs
  cluster_endpoint_private_access      = true

  # Grants the identity running terraform cluster-admin via EKS access entries
  enable_cluster_creator_admin_permissions = true
  authentication_mode                      = "API"

  vpc_id     = var.vpc_id
  subnet_ids = var.private_subnet_ids

  cluster_enabled_log_types = ["api", "audit", "authenticator"]

  cluster_addons = {
    coredns                = { most_recent = true }
    kube-proxy             = { most_recent = true }
    eks-pod-identity-agent = { most_recent = true }
    vpc-cni = {
      most_recent    = true
      before_compute = true
      # Enables the eBPF network-policy agent so Kubernetes NetworkPolicies are enforced
      configuration_values = jsonencode({
        enableNetworkPolicy = "true"
      })
    }
  }

  eks_managed_node_groups = {
    general = {
      ami_type       = "AL2023_x86_64_STANDARD"
      instance_types = var.node_instance_types
      capacity_type  = var.node_capacity_type

      # Spread across all private subnets (= all AZs).
      # EKS auto-tags the ASG for Cluster Autoscaler discovery.
      min_size     = var.node_min_size
      max_size     = var.node_max_size
      desired_size = var.node_desired_size

      update_config = {
        max_unavailable_percentage = 33
      }

      labels = {
        workload = "general"
      }
    }
  }
}
