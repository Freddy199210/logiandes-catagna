# Roles de IAM: cada tipo de nodo solo puede leer su rama de Parameter Store y la CA.
# Los secretos de las cuentas de servicio y de pgBackRest no son legibles por ningún nodo.

data "aws_caller_identity" "actual" {}

locals {
  arn_ssm = "arn:aws:ssm:${local.region}:${data.aws_caller_identity.actual.account_id}:parameter"
}

data "aws_iam_policy_document" "confianza_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "minio" {
  statement {
    sid       = "SecretosMinIO"
    actions   = ["ssm:GetParameter"]
    resources = ["${local.arn_ssm}${local.prefijo_ssm}/minio/*", "${local.arn_ssm}${var.ca_parametro}"]
  }
}

data "aws_iam_policy_document" "kms" {
  statement {
    sid       = "SecretosKMS"
    actions   = ["ssm:GetParameter"]
    resources = ["${local.arn_ssm}${local.prefijo_ssm}/kms/*", "${local.arn_ssm}${var.ca_parametro}"]
  }
}

resource "aws_iam_role" "minio" {
  name               = "${var.nombre}-almacen-minio"
  assume_role_policy = data.aws_iam_policy_document.confianza_ec2.json
  tags               = var.etiquetas
}

resource "aws_iam_role_policy" "minio" {
  name   = "secretos-minio"
  role   = aws_iam_role.minio.id
  policy = data.aws_iam_policy_document.minio.json
}

resource "aws_iam_instance_profile" "minio" {
  name = "${var.nombre}-almacen-minio"
  role = aws_iam_role.minio.name
}

resource "aws_iam_role" "kms" {
  name               = "${var.nombre}-almacen-kms"
  assume_role_policy = data.aws_iam_policy_document.confianza_ec2.json
  tags               = var.etiquetas
}

resource "aws_iam_role_policy" "kms" {
  name   = "secretos-kms"
  role   = aws_iam_role.kms.id
  policy = data.aws_iam_policy_document.kms.json
}

resource "aws_iam_instance_profile" "kms" {
  name = "${var.nombre}-almacen-kms"
  role = aws_iam_role.kms.name
}
