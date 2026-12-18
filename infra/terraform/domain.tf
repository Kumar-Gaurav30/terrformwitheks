# ACM certificate for both environments, validated through DNS records that
# Terraform creates in Cloudflare. The ALBs use this certificate for HTTPS.
# App records (staging/app -> ALB) are created later by ExternalDNS.

data "cloudflare_zone" "this" {
  name = var.cloudflare_zone_name
}

resource "aws_acm_certificate" "app" {
  domain_name               = var.staging_hostname
  subject_alternative_names = [var.prod_hostname]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_record" "acm_validation" {
  for_each = {
    for dvo in aws_acm_certificate.app.domain_validation_options : dvo.domain_name => {
      name  = trimsuffix(dvo.resource_record_name, ".")
      value = trimsuffix(dvo.resource_record_value, ".")
      type  = dvo.resource_record_type
    }
  }

  zone_id         = data.cloudflare_zone.this.id
  name            = each.value.name
  content         = each.value.value
  type            = each.value.type
  ttl             = 60
  proxied         = false # validation records must be DNS-only
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "app" {
  certificate_arn         = aws_acm_certificate.app.arn
  validation_record_fqdns = [for r in cloudflare_record.acm_validation : r.hostname]
}
