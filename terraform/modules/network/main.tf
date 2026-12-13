# 3-AZ VPC with three subnet tiers:
#   public   (/24) - ALB + NAT gateways         10.0.96.0/24 .. 10.0.98.0/24
#   private  (/19) - EKS nodes + pods (VPC CNI)  10.0.0.0/19  .. 10.0.64.0/19
#   database (/24) - RDS + ElastiCache, no route to the internet
# The large private subnets matter because every pod gets a VPC IP.

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.21"

  name = var.name
  cidr = var.vpc_cidr
  azs  = var.azs

  private_subnets  = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 3, i)]
  public_subnets   = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 8, 96 + i)]
  database_subnets = [for i, _ in var.azs : cidrsubnet(var.vpc_cidr, 8, 104 + i)]

  create_database_subnet_group       = true
  create_database_subnet_route_table = true # isolated: no NAT / IGW route

  enable_nat_gateway     = true
  single_nat_gateway     = var.single_nat_gateway
  one_nat_gateway_per_az = !var.single_nat_gateway

  enable_dns_hostnames = true
  enable_dns_support   = true

  # Subnet discovery tags for the AWS Load Balancer Controller
  public_subnet_tags = {
    "kubernetes.io/role/elb"                    = 1
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb"           = 1
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
}
