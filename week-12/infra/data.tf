# --- RDS MySQL ------------------------------------------------------------------------

resource "aws_db_subnet_group" "db" {
  name       = "${local.name}-db"
  subnet_ids = module.vpc.private_subnets
}

resource "aws_db_instance" "db" {
  identifier = "${local.name}-db"
  engine     = "mysql"
  # 8.4 LTS, not the handbook's 8.0: 8.0 left RDS standard support on 2026-07-31, so a new
  # 8.0 instance is billed for Extended Support on top of the instance price.
  engine_version    = "8.4"
  instance_class    = "db.t4g.micro" # Graviton: a bit cheaper than db.t3.micro
  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "propertylite"
  username = "admin"

  # Depth item: Secrets Manager. RDS generates the master password and stores it in a
  # Secrets Manager secret it manages. Terraform never sees the password, so it isn't in
  # this code or in state; the ECS task definition only references the secret's ARN.
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.db.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  multi_az               = false # trade-off: see architecture.md

  backup_retention_period = 1 # automated backups on (needed for point-in-time restore)
  skip_final_snapshot     = true
  deletion_protection     = false # training env: destroyed at the end of every session
  apply_immediately       = true
}

locals {
  db_secret_arn = aws_db_instance.db.master_user_secret[0].secret_arn
}

# --- Seed data: PII-free CSV (from ../data/extract_properties.py) in a private bucket ---

resource "aws_s3_bucket" "seed" {
  bucket        = "${local.name}-seed-${local.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "seed" {
  bucket                  = aws_s3_bucket.seed.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "seed" {
  bucket = aws_s3_bucket.seed.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_object" "properties_csv" {
  bucket = aws_s3_bucket.seed.id
  key    = "properties.csv"
  source = "${path.module}/../data/properties.csv"
  etag   = filemd5("${path.module}/../data/properties.csv")
}
