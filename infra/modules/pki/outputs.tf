output "ca_cert_pem" {
  description = "Certificado público de la CA."
  value       = tls_self_signed_cert.ca.cert_pem
}

output "ca_key_pem" {
  description = "Clave privada de la CA (solo para firmar dentro de OpenTofu; nunca sale del estado cifrado)."
  value       = tls_private_key.ca.private_key_pem
  sensitive   = true
}

output "ca_parametro" {
  description = "Ruta del certificado de la CA en Parameter Store."
  value       = aws_ssm_parameter.ca.name
}
