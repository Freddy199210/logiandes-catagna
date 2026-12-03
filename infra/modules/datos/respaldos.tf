# Repositorio de pgBackRest (provisional hasta la Tarea 4, que lo migra a MinIO con Vault).
# Doble cifrado: pgBackRest cifra en el cliente (aes-256-cbc, clave en Parameter Store) y S3
# cifra en reposo (SSE-S3). Sin acceso público y solo TLS.

data "aws_caller_identity" "actual" {}

resource "aws_s3_bucket" "respaldos" {
  bucket        = "logiandes-catagna-pgbackrest-${data.aws_caller_identity.actual.account_id}"
  force_destroy = true # entorno dev: tofu destroy debe poder vaciarlo (en producción: false + Object Lock)
  tags          = merge(var.etiquetas, { Name = "${var.nombre}-pgbackrest", Capa = "datos" })
}

resource "aws_s3_bucket_public_access_block" "respaldos" {
  bucket                  = aws_s3_bucket.respaldos.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "respaldos" {
  bucket = aws_s3_bucket.respaldos.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "respaldos" {
  bucket = aws_s3_bucket.respaldos.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Sin versionado: la retención la gobierna pgBackRest (expire). Con versionado, los archivos
# expirados seguirían ocupando espacio como versiones no actuales.
resource "aws_s3_bucket_lifecycle_configuration" "respaldos" {
  bucket = aws_s3_bucket.respaldos.id
  rule {
    id     = "cargas-incompletas"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_policy" "respaldos" {
  bucket = aws_s3_bucket.respaldos.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "SoloTLS"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.respaldos.arn, "${aws_s3_bucket.respaldos.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.respaldos]
}
