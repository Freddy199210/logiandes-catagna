# Módulo pki: autoridad de certificación propia del laboratorio (Tarea 4). La comparten la capa de
# datos (PostgreSQL) y la de almacenamiento (MinIO, KES, Vault). La clave privada solo existe en el
# estado cifrado de OpenTofu; el certificado público se publica en Parameter Store.

resource "tls_private_key" "ca" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_self_signed_cert" "ca" {
  private_key_pem       = tls_private_key.ca.private_key_pem
  is_ca_certificate     = true
  validity_period_hours = var.vigencia_horas
  allowed_uses          = ["cert_signing", "crl_signing", "digital_signature"]

  subject {
    common_name  = "LogiAndes CA del laboratorio (${var.entorno})"
    organization = "LogiAndes"
  }
}

resource "aws_ssm_parameter" "ca" {
  name  = "/logiandes/${var.entorno}/pki/ca"
  type  = "String" # certificado público
  value = tls_self_signed_cert.ca.cert_pem
  tags  = var.etiquetas
}
