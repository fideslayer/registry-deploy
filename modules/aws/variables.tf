variable "region" {
  type        = string
  description = "AWS region. Must match the provider region of the calling root."
}

variable "domain" {
  type        = string
  description = "Public hostname of the registry, for example registry.example.com. Also used as the ACM certificate name."
}

variable "registry_version" {
  type        = string
  description = "Registry release tag, SemVer without a v prefix. The image is ghcr.io/fideslayer/registry:<registry_version>."

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.registry_version))
    error_message = "registry_version must be SemVer without a v prefix, for example 0.1.0."
  }
}

variable "auth_service_url" {
  type        = string
  description = "Base URL of the FidesLayer auth-service. Used as AUTH_SERVICE_URL and as REGISTRY_TOKEN_ISSUER."
}

variable "cors_origin" {
  type        = string
  description = "Web app origin allowed by CORS. Used as API_CORS_ALLOWED_ORIGINS."
}

variable "registry_pull_token" {
  type        = string
  description = "Optional GitHub token that can read ghcr.io/fideslayer/registry. Stored in Secrets Manager and used as ECS repository credentials. Leave null while the image is public."
  sensitive   = true
  default     = null
}

variable "scoped_token_jwks_url" {
  type        = string
  description = "Optional JWKS URL that verifies scoped tokens. Used as REGISTRY_SCOPED_TOKEN_JWKS_URL. Empty string when unset."
  default     = ""
}

variable "name" {
  type        = string
  description = "Name prefix for all resources created by this module."
  default     = "fideslayer-registry"
}

variable "vpc_id" {
  type        = string
  description = "Existing VPC to use. Null creates a new VPC with two public and two private subnets. When set, public_subnet_ids and private_subnet_ids are required."
  default     = null
}

variable "vpc_cidr" {
  type        = string
  description = "CIDR block for the VPC this module creates. Ignored when vpc_id is set."
  default     = "10.42.0.0/16"
}

variable "public_subnet_ids" {
  type        = list(string)
  description = "Two public subnet IDs in different AZs, for the load balancer. Required with vpc_id. Also used for tasks when public_tasks = true."
  default     = null
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "Two private subnet IDs in different AZs, for tasks, RDS and EFS mount targets. Required with vpc_id. Private subnets need a NAT route to reach GHCR and the auth-service."
  default     = null
}

variable "public_tasks" {
  type        = bool
  description = "Run tasks in public subnets with public IPs instead of private subnets behind NAT. Cheaper (no NAT gateway) and less isolated. Default false."
  default     = false
}

variable "alb_access_logs_enabled" {
  type        = bool
  description = "Write load balancer access logs to an S3 bucket this module creates. Default true. Turn off only if you ship logs another way."
  default     = true
}

variable "acm_certificate_arn" {
  type        = string
  description = "Existing ACM certificate ARN for domain, in this region. Null creates one. A new certificate needs DNS validation (see the module outputs) before the HTTPS listener works."
  default     = null
}

variable "db_instance_class" {
  type        = string
  description = "RDS instance class for the registry database."
  default     = "db.t4g.micro"
}

variable "task_cpu" {
  type        = number
  description = "Fargate task CPU units."
  default     = 512
}

variable "task_memory" {
  type        = number
  description = "Fargate task memory in MiB. Must be valid for task_cpu."
  default     = 1024
}
