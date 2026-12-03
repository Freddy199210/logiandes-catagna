# Secretos de la capa de datos: se generan aquí y se guardan en Parameter Store (SecureString,
# clave administrada aws/ssm, nivel estándar sin costo). Solo existen en el estado de OpenTofu,
# que está cifrado (backend.tf), y en Parameter Store. Nunca en Git ni en user_data.

resource "random_password" "secreto" {
  for_each = toset(["pg/superusuario", "pg/replicacion", "pg/rewind", "pg/restapi", "pg/app", "pgbackrest/cifrado"])
  length   = each.key == "pgbackrest/cifrado" ? 48 : 32
  special  = false
}

resource "aws_ssm_parameter" "secreto" {
  for_each = toset(keys(random_password.secreto))
  name     = "${local.prefijo_ssm}/${each.key}"
  type     = "SecureString"
  value    = random_password.secreto[each.key].result
  tags     = var.etiquetas
}

# ---------------------------------------------------------------------------
# PKI propia del clúster: CA y un certificado por miembro (servidor y cliente de replicación).
# SAN: IP del miembro, su nombre DNS interno, "localhost" y 127.0.0.1 (las aplicaciones entran
# por el HAProxy local y verifican con sslmode=verify-full contra esta CA).
# ---------------------------------------------------------------------------
resource "tls_private_key" "ca" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_self_signed_cert" "ca" {
  private_key_pem       = tls_private_key.ca.private_key_pem
  is_ca_certificate     = true
  validity_period_hours = 24 * 365
  allowed_uses          = ["cert_signing", "crl_signing", "digital_signature"]

  subject {
    common_name  = "LogiAndes CA de datos (dev)"
    organization = "LogiAndes"
  }
}

resource "tls_private_key" "nodo" {
  for_each    = local.miembros
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_cert_request" "nodo" {
  for_each        = local.miembros
  private_key_pem = tls_private_key.nodo[each.key].private_key_pem
  dns_names       = [each.key, "localhost", "ip-${replace(each.value.ip, ".", "-")}.${local.region}.compute.internal"]
  ip_addresses    = [each.value.ip, "127.0.0.1"]

  subject {
    common_name  = each.key
    organization = "LogiAndes"
  }
}

resource "tls_locally_signed_cert" "nodo" {
  for_each              = local.miembros
  cert_request_pem      = tls_cert_request.nodo[each.key].cert_request_pem
  ca_private_key_pem    = tls_private_key.ca.private_key_pem
  ca_cert_pem           = tls_self_signed_cert.ca.cert_pem
  validity_period_hours = 24 * 90
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth", "client_auth"]
}

resource "aws_ssm_parameter" "tls_ca" {
  name  = "${local.prefijo_ssm}/tls/ca"
  type  = "String" # certificado público
  value = tls_self_signed_cert.ca.cert_pem
  tags  = var.etiquetas
}

resource "aws_ssm_parameter" "tls_crt" {
  for_each = local.miembros
  name     = "${local.prefijo_ssm}/tls/${each.key}/crt"
  type     = "String"
  value    = tls_locally_signed_cert.nodo[each.key].cert_pem
  tags     = var.etiquetas
}

resource "aws_ssm_parameter" "tls_key" {
  for_each = local.miembros
  name     = "${local.prefijo_ssm}/tls/${each.key}/key"
  type     = "SecureString"
  value    = tls_private_key.nodo[each.key].private_key_pem
  tags     = var.etiquetas
}
