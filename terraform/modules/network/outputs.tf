output "vpc_id" {
  value = module.vpc.vpc_id
}

output "vpc_cidr" {
  value = module.vpc.vpc_cidr_block
}

# depends_on ensures NAT gateways + routes exist before anything (EKS nodes)
# is launched into the private subnets, so nodes can pull images on boot.
output "private_subnet_ids" {
  value      = module.vpc.private_subnets
  depends_on = [module.vpc]
}

output "public_subnet_ids" {
  value = module.vpc.public_subnets
}

output "database_subnet_ids" {
  value = module.vpc.database_subnets
}

output "database_subnet_group_name" {
  value = module.vpc.database_subnet_group_name
}
