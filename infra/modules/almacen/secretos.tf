# Secretos y certificados del almacenamiento. Se generan aquí, viven solo en el estado cifrado de
# OpenTofu y en Parameter Store (SecureString). Ninguna clave privada se escribe en el repositorio.
#
#   <prefijo>/minio/...      lo leen los nodos MinIO (rol de IAM minio)
#   <prefijo>/kms/...        lo lee el nodo de claves (rol de IAM kms)
#   <prefijo>/servicios/...  claves de las cuentas de servicio: solo el operador (no los nodos)
#   <prefijo>/pgbackrest/... clave de cifrado del repo2 de pgBackRest: solo el operador

locals {
  # cuentas de servicio de MinIO (una por servicio, ver storage/politicas/)
  servicios = toset(["svc-pgbackrest", "svc-pgbackrest-expira", "svc-restauracion", "svc-pedidos", "svc-evidencias", "svc-auditoria"])

  secretos = merge(
    { "minio/root-clave" = 40, "pgbackrest/cifrado-repo2" = 48 },
    { for s in local.servicios : "servicios/${s}" => 40 }
  )

  # certificados: SAN y usos
  certificados = merge(
    { for k, v in local.minio : "minio/tls/${k}" => {
      cn   = "${k}.${local.dominio}"
      dns  = ["${k}.${local.dominio}", k, "s3.${local.dominio}", "localhost"]
      ips  = [v.ip, "127.0.0.1"]
      usos = ["digital_signature", "key_encipherment", "server_auth", "client_auth"]
    } },
    {
      # identidad mTLS de MinIO ante KES (la misma en los cuatro nodos)
      "minio/kes-cliente" = { cn = "minio", dns = [], ips = [], usos = ["digital_signature", "client_auth"] }
      "kms/tls/kes" = {
        cn   = "kms.${local.dominio}", dns = ["kms.${local.dominio}", "kms", "localhost"], ips = [local.kms.ip, "127.0.0.1"]
        usos = ["digital_signature", "key_encipherment", "server_auth"]
      }
      "kms/tls/vault" = {
        cn   = "kms.${local.dominio}", dns = ["kms.${local.dominio}", "localhost"], ips = [local.kms.ip, "127.0.0.1"]
        usos = ["digital_signature", "key_encipherment", "server_auth"]
      }
    }
  )
}

resource "random_password" "secreto" {
  for_each = local.secretos
  length   = each.value
  special  = false
}

resource "aws_ssm_parameter" "secreto" {
  for_each = toset(keys(local.secretos))
  name     = "${local.prefijo_ssm}/${each.key}"
  type     = "SecureString"
  value    = random_password.secreto[each.key].result
  tags     = var.etiquetas
}

resource "aws_ssm_parameter" "root_usuario" {
  name  = "${local.prefijo_ssm}/minio/root-usuario"
  type  = "String"
  value = "logiandes-admin"
  tags  = var.etiquetas
}

resource "tls_private_key" "cert" {
  for_each    = local.certificados
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_cert_request" "cert" {
  for_each        = local.certificados
  private_key_pem = tls_private_key.cert[each.key].private_key_pem
  dns_names       = each.value.dns
  ip_addresses    = each.value.ips

  subject {
    common_name  = each.value.cn
    organization = "LogiAndes"
  }
}

resource "tls_locally_signed_cert" "cert" {
  for_each              = local.certificados
  cert_request_pem      = tls_cert_request.cert[each.key].cert_request_pem
  ca_private_key_pem    = var.ca_key_pem
  ca_cert_pem           = var.ca_cert_pem
  validity_period_hours = 24 * 90
  allowed_uses          = each.value.usos
}

resource "aws_ssm_parameter" "tls_crt" {
  for_each = local.certificados
  name     = "${local.prefijo_ssm}/${each.key}/crt"
  type     = "String"
  value    = tls_locally_signed_cert.cert[each.key].cert_pem
  tags     = var.etiquetas
}

resource "aws_ssm_parameter" "tls_key" {
  for_each = local.certificados
  name     = "${local.prefijo_ssm}/${each.key}/key"
  type     = "SecureString"
  value    = tls_private_key.cert[each.key].private_key_pem
  tags     = var.etiquetas
}

# KES necesita el certificado PÚBLICO del cliente MinIO para calcular su identidad (política)
resource "aws_ssm_parameter" "identidad_minio" {
  name  = "${local.prefijo_ssm}/kms/minio-cliente-crt"
  type  = "String"
  value = tls_locally_signed_cert.cert["minio/kes-cliente"].cert_pem
  tags  = var.etiquetas
}
