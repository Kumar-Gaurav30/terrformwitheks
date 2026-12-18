resource "random_password" "docdb" {
  length  = 32
  special = false
}

resource "aws_docdb_subnet_group" "this" {
  name       = var.name
  subnet_ids = module.vpc.private_subnets
}

resource "aws_docdb_cluster_parameter_group" "this" {
  name   = "${var.name}-tls"
  family = "docdb5.0"

  parameter {
    name         = "tls"
    value        = "enabled"
    apply_method = "pending-reboot"
  }

  parameter {
    name         = "audit_logs"
    value        = "enabled"
    apply_method = "pending-reboot"
  }
}

resource "aws_security_group" "docdb" {
  name_prefix = "${var.name}-docdb-"
  description = "DocumentDB: allow 27017 from EKS nodes only"
  vpc_id      = module.vpc.vpc_id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "docdb_from_nodes" {
  security_group_id            = aws_security_group.docdb.id
  description                  = "MongoDB API from EKS nodes"
  referenced_security_group_id = module.eks.node_security_group_id
  from_port                    = 27017
  to_port                      = 27017
  ip_protocol                  = "tcp"
}

resource "aws_docdb_cluster" "this" {
  cluster_identifier = var.name
  engine             = "docdb"
  engine_version     = "5.0.0"

  master_username = "docdbadmin"
  master_password = random_password.docdb.result

  db_subnet_group_name            = aws_docdb_subnet_group.this.name
  vpc_security_group_ids          = [aws_security_group.docdb.id]
  db_cluster_parameter_group_name = aws_docdb_cluster_parameter_group.this.name

  storage_encrypted               = true
  enabled_cloudwatch_logs_exports = ["audit"]
  backup_retention_period         = 7

  # Test account settings: make `terraform destroy` painless.
  skip_final_snapshot = true
  deletion_protection = false
}

resource "aws_docdb_cluster_instance" "this" {
  count = var.docdb_instance_count

  identifier         = "${var.name}-${count.index}"
  cluster_identifier = aws_docdb_cluster.this.id
  instance_class     = var.docdb_instance_class
}

# The app reads these fields through External Secrets. Note: the password also
# lives in Terraform state, so protect the state file (use an encrypted S3 backend
# beyond a test account).
resource "aws_secretsmanager_secret" "docdb" {
  name                    = "${var.name}/docdb"
  recovery_window_in_days = 0 # test account: allow immediate re-create after destroy
}

resource "aws_secretsmanager_secret_version" "docdb" {
  secret_id = aws_secretsmanager_secret.docdb.id
  secret_string = jsonencode({
    username = aws_docdb_cluster.this.master_username
    password = random_password.docdb.result
    host     = aws_docdb_cluster.this.endpoint
    port     = tostring(aws_docdb_cluster.this.port)
  })
}
