variable "repositories" {
  description = "Repository names (one per microservice)"
  type        = list(string)
}

variable "prefix" {
  description = "Namespace prefix, e.g. 'ecommerce' -> ecommerce/product-service"
  type        = string
}

variable "force_delete" {
  description = "Allow destroying repos that still contain images"
  type        = bool
  default     = false
}

variable "keep_images" {
  type    = number
  default = 20
}
