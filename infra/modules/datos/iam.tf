# Roles de IAM de los nodos de datos: sin claves de acceso. pgBackRest (repo1-s3-key-type=auto)
# y el script de secretos obtienen credenciales temporales del perfil de instancia por IMDSv2.

data "aws_iam_policy_document" "confianza_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# --- Miembros: lectura/escritura del repositorio y lectura de sus secretos -----------------
resource "aws_iam_role" "miembro" {
  name               = "${var.nombre}-datos-miembro"
  assume_role_policy = data.aws_iam_policy_document.confianza_ec2.json
  tags               = var.etiquetas
}

data "aws_iam_policy_document" "miembro" {
  statement {
    sid       = "ListarRepositorio"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.respaldos.arn]
  }
  statement {
    sid       = "ObjetosRepositorio"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.respaldos.arn}/*"]
  }
  statement {
    sid       = "SecretosDelCluster"
    actions   = ["ssm:GetParameter"]
    resources = ["arn:aws:ssm:${local.region}:${data.aws_caller_identity.actual.account_id}:parameter${local.prefijo_ssm}/*"]
  }
}

resource "aws_iam_role_policy" "miembro" {
  name   = "repositorio-y-secretos"
  role   = aws_iam_role.miembro.id
  policy = data.aws_iam_policy_document.miembro.json
}

resource "aws_iam_instance_profile" "miembro" {
  name = "${var.nombre}-datos-miembro"
  role = aws_iam_role.miembro.name
}

# --- Restauración: solo lectura del repositorio y de la clave de cifrado ---------------------
resource "aws_iam_role" "restauracion" {
  name               = "${var.nombre}-datos-restauracion"
  assume_role_policy = data.aws_iam_policy_document.confianza_ec2.json
  tags               = var.etiquetas
}

data "aws_iam_policy_document" "restauracion" {
  statement {
    sid       = "ListarRepositorio"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.respaldos.arn]
  }
  statement {
    sid       = "LeerRepositorio"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.respaldos.arn}/*"]
  }
  statement {
    sid       = "ClaveDelRepositorio"
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.secreto["pgbackrest/cifrado"].arn, aws_ssm_parameter.tls_ca.arn]
  }
}

resource "aws_iam_role_policy" "restauracion" {
  name   = "repositorio-solo-lectura"
  role   = aws_iam_role.restauracion.id
  policy = data.aws_iam_policy_document.restauracion.json
}

resource "aws_iam_instance_profile" "restauracion" {
  name = "${var.nombre}-datos-restauracion"
  role = aws_iam_role.restauracion.name
}
