# Arranque (se ejecuta una sola vez, con estado local excluido de Git):
#   1) bucket S3 para el estado remoto: versionado, cifrado, sin acceso público y solo TLS;
#   2) alerta de presupuesto, que la tarea exige configurar antes de desplegar.

terraform {
  required_version = ">= 1.8"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = { Proyecto = "logiandes", Gestionado = "opentofu", Componente = "bootstrap" }
  }
}

variable "region" {
  description = "Región del bucket de estado."
  type        = string
  default     = "us-east-2"
}

variable "email_alertas" {
  description = "Correo que recibe las alertas de presupuesto (se pasa en bootstrap.tfvars, excluido de Git)."
  type        = string
}

variable "presupuesto_usd" {
  description = "Presupuesto mensual en USD para la cuenta del curso."
  type        = number
  default     = 10
}

data "aws_caller_identity" "actual" {}

resource "aws_s3_bucket" "estado" {
  bucket        = "logiandes-catagna-tfstate-${data.aws_caller_identity.actual.account_id}"
  force_destroy = false
}

resource "aws_s3_bucket_versioning" "estado" {
  bucket = aws_s3_bucket.estado.id
  versioning_configuration {
    status = "Enabled" # permite recuperar versiones anteriores del estado
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "estado" {
  bucket = aws_s3_bucket.estado.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "estado" {
  bucket                  = aws_s3_bucket.estado.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "solo_tls" {
  bucket = aws_s3_bucket.estado.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenegarSinTLS"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.estado.arn, "${aws_s3_bucket.estado.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.estado]
}

resource "aws_s3_bucket_lifecycle_configuration" "estado" {
  bucket = aws_s3_bucket.estado.id
  rule {
    id     = "expirar-versiones-antiguas"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
}

resource "aws_budgets_budget" "mensual" {
  name         = "logiandes-curso-mensual"
  budget_type  = "COST"
  limit_amount = tostring(var.presupuesto_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.email_alertas]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.email_alertas]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.email_alertas]
  }
}

output "bucket_estado" {
  description = "Nombre del bucket para bucket_estado en envs/dev/terraform.tfvars."
  value       = aws_s3_bucket.estado.bucket
}

output "presupuesto" {
  description = "Presupuesto mensual configurado con alertas al 50 %, 80 % (pronóstico) y 100 %."
  value       = "${var.presupuesto_usd} USD/mes"
}
