variable "name" {
  description = "Name prefix for network resources"
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR block (must be a /16 for the subnet math in main.tf)"
  type        = string
}

variable "azs" {
  description = "Availability zones to spread subnets across"
  type        = list(string)
}

variable "cluster_name" {
  description = "EKS cluster name, used for subnet discovery tags"
  type        = string
}

variable "single_nat_gateway" {
  description = "true = one shared NAT (cheap, POC); false = one NAT per AZ (HA)"
  type        = bool
  default     = true
}
