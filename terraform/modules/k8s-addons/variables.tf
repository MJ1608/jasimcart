variable "cluster_name" {
  type = string
}

variable "oidc_provider_arn" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "region" {
  type = string
}

variable "lbc_chart_version" {
  type    = string
  default = "1.11.0"
}

variable "metrics_server_chart_version" {
  type    = string
  default = "3.12.2"
}

variable "cluster_autoscaler_chart_version" {
  type    = string
  default = "9.43.2"
}
