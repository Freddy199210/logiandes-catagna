output "miembros" {
  description = "Miembros del clúster: zona, IP privada fija e ID de instancia."
  value = {
    for k, i in aws_instance.miembro : k => {
      zona       = i.availability_zone
      ip_privada = i.private_ip
      id         = i.id
    }
  }
}

output "restauracion" {
  description = "Nodo aislado de restauración PITR (null si no se creó)."
  value = var.crear_restauracion ? {
    zona       = aws_instance.restauracion[0].availability_zone
    ip_privada = aws_instance.restauracion[0].private_ip
    id         = aws_instance.restauracion[0].id
  } : null
}

output "grupo_seguridad_restauracion" {
  description = "Grupo de seguridad del nodo de restauración."
  value       = aws_security_group.restauracion.id
}

output "bucket_respaldos" {
  description = "Bucket S3 del repositorio de pgBackRest."
  value       = aws_s3_bucket.respaldos.bucket
}

output "prefijo_ssm" {
  description = "Prefijo de Parameter Store donde viven los secretos y certificados de la capa de datos."
  value       = local.prefijo_ssm
}

output "ca_pem" {
  description = "Certificado público de la CA del clúster (para sslrootcert en los clientes)."
  value       = tls_self_signed_cert.ca.cert_pem
}
