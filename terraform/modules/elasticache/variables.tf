variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "allowed_security_groups" {
  description = "Map of static label => security group ID allowed to connect (static keys keep for_each plannable)"
  type        = map(string)
}

variable "engine_version" {
  type    = string
  default = "7.1"
}

variable "node_type" {
  type    = string
  default = "cache.t4g.micro"
}

variable "num_cache_clusters" {
  description = "1 = single node; >=2 = primary + replicas with Multi-AZ failover"
  type        = number
  default     = 2
}
