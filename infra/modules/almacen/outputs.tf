output "minio" {
  description = "Nodos MinIO: zona, IP fija, ID de instancia y de sus unidades de datos."
  value = {
    for k, i in aws_instance.minio : k => {
      zona       = i.availability_zone
      ip_privada = i.private_ip
      id         = i.id
      unidades   = { for u, d in local.unidades : u => aws_ebs_volume.unidad[u].id if d.nodo == k }
    }
  }
}

output "kms" {
  description = "Nodo de claves (Vault + KES)."
  value = {
    zona       = aws_instance.kms.availability_zone
    ip_privada = aws_instance.kms.private_ip
    id         = aws_instance.kms.id
  }
}

output "grupos_seguridad" {
  description = "Grupos de seguridad del almacenamiento (para la salida temporal)."
  value = {
    almacen = aws_security_group.almacen.id
    kms     = aws_security_group.kms.id
  }
}

output "prefijo_ssm" {
  description = "Prefijo de Parameter Store del almacenamiento."
  value       = local.prefijo_ssm
}

output "dominio" {
  description = "Dominio interno de los nodos (resuelto con /etc/hosts)."
  value       = local.dominio
}
