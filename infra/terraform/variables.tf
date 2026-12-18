variable "region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

variable "name" {
  description = "Name prefix for the cluster and related resources. The Secrets Manager path in gitops/base/externalsecret.yaml assumes the default."
  type        = string
  default     = "secure-demo"
}

variable "cluster_version" {
  description = "EKS Kubernetes version. Check it is in standard support first: aws eks describe-cluster-versions --region <region>."
  type        = string
  default     = "1.37"
}

variable "cloudflare_zone_name" {
  description = "Cloudflare DNS zone that holds the app hostnames."
  type        = string
  default     = "devopsninja.space"
}

variable "staging_hostname" {
  description = "Public hostname of the staging environment (must be inside the zone)."
  type        = string
  default     = "staging.devopsninja.space"
}

variable "prod_hostname" {
  description = "Public hostname of the production environment (must be inside the zone)."
  type        = string
  default     = "app.devopsninja.space"
}

variable "node_instance_types" {
  description = "Instance types for the managed node group. Falco needs EC2 nodes (no Fargate)."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "api_allowed_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint. Restrict to your office/VPN IP."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "github_repo" {
  description = "GitHub repository allowed to push images, as <org>/<repo>."
  type        = string
}

variable "create_github_oidc_provider" {
  description = "Create the GitHub Actions OIDC provider. Set to false if the account already has one."
  type        = bool
  default     = true
}

variable "docdb_instance_class" {
  description = "DocumentDB instance class."
  type        = string
  default     = "db.t3.medium"
}

variable "docdb_instance_count" {
  description = "Number of DocumentDB instances (1 is enough for a test account)."
  type        = number
  default     = 1
}

variable "alert_email" {
  description = "Email address subscribed to Falco alerts. Leave empty to skip the subscription."
  type        = string
  default     = ""
}
