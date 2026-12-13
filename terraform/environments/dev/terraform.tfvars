# Non-secret settings for the dev environment. No credentials belong here.
project     = "ecommerce"
environment = "dev"
aws_region  = "us-west-2"

vpc_cidr           = "10.0.0.0/16"
single_nat_gateway = true # set false for one NAT per AZ (full HA, ~2x NAT cost)

cluster_version = "1.35"
# eks_public_access_cidrs = ["203.0.113.10/32"]  # <- your IP

node_instance_types = ["t3.medium"]
node_capacity_type  = "ON_DEMAND" # SPOT to cut cost ~60-70%
node_min_size       = 2
node_desired_size   = 3
node_max_size       = 6

db_instance_class = "db.t4g.micro"
db_multi_az       = true

redis_node_type = "cache.t4g.micro"
redis_num_nodes = 2
