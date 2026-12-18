output "region" {
  value = var.region
}

output "cluster_name" {
  value = module.eks.cluster_name
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "ecr_registry" {
  description = "Registry host used in gitops/overlays/*/kustomization.yaml."
  value       = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.region}.amazonaws.com"
}

output "github_ci_role_arn" {
  description = "Set this as the AWS_ROLE_ARN repository variable in GitHub."
  value       = aws_iam_role.github_ci.arn
}

output "external_secrets_role_arn" {
  value = module.external_secrets_irsa.iam_role_arn
}

output "lb_controller_role_arn" {
  value = module.lb_controller_irsa.iam_role_arn
}

output "falcosidekick_role_arn" {
  value = module.falcosidekick_irsa.iam_role_arn
}

output "falco_sns_topic_arn" {
  value = aws_sns_topic.falco_alerts.arn
}

output "docdb_secret_name" {
  value = aws_secretsmanager_secret.docdb.name
}

output "docdb_endpoint" {
  value = aws_docdb_cluster.this.endpoint
}

output "acm_certificate_arn" {
  description = "Certificate the ALB ingresses use for HTTPS."
  value       = aws_acm_certificate_validation.app.certificate_arn
}

output "staging_hostname" {
  value = var.staging_hostname
}

output "prod_hostname" {
  value = var.prod_hostname
}

output "cloudflare_zone_name" {
  value = var.cloudflare_zone_name
}
