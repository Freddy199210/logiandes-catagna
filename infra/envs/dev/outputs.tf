output "lb_url" {
  description = "URL pública del servicio a través del balanceador."
  value       = module.compute.lb_url
}

output "lb_dns" {
  description = "DNS del balanceador (para el monitor de disponibilidad)."
  value       = module.compute.lb_dns
}

output "target_group_arn" {
  description = "ARN del grupo de destino (salud de los nodos)."
  value       = module.compute.target_group_arn
}

output "bastion_ip_publica" {
  description = "IP pública del bastión."
  value       = module.compute.bastion_ip_publica
}

output "nodos" {
  description = "Nodos de aplicación por zona."
  value       = module.compute.nodos
}

output "subredes" {
  description = "CIDR de las subredes por capa y zona."
  value       = module.network.cidrs
}

output "datos_miembros" {
  description = "Miembros del clúster PostgreSQL (Patroni + etcd): zona, IP fija e ID."
  value       = module.datos.miembros
}

output "datos_restauracion" {
  description = "Nodo aislado para la restauración PITR."
  value       = module.datos.restauracion
}

output "bucket_respaldos" {
  description = "Bucket S3 del repositorio de pgBackRest."
  value       = module.datos.bucket_respaldos
}

output "prefijo_ssm" {
  description = "Prefijo de Parameter Store con los secretos de la capa de datos."
  value       = module.datos.prefijo_ssm
}

output "ca_datos_pem" {
  description = "Certificado de la CA del clúster (público)."
  value       = module.datos.ca_pem
}

output "almacen_minio" {
  description = "Nodos MinIO (Tarea 4)."
  value       = module.almacen.minio
}

output "almacen_kms" {
  description = "Nodo de claves Vault + KES (Tarea 4)."
  value       = module.almacen.kms
}

output "prefijo_ssm_almacen" {
  description = "Prefijo de Parameter Store del almacenamiento."
  value       = module.almacen.prefijo_ssm
}

output "salida_temporal" {
  description = "Indica si la salida temporal de aprovisionamiento está activa (debe ser false al terminar)."
  value       = var.salida_temporal
}

output "tiempo_retiro_esperado_s" {
  description = "Tiempo esperado para retirar un nodo caído (interval × unhealthy_threshold)."
  value       = module.compute.tiempo_retiro_esperado_s
}

output "ssh_ejemplo" {
  description = "Cómo entrar a un nodo a través del bastión (ProxyJump)."
  value       = "ssh -i ~/.ssh/logiandes_ed25519 -J deploy@${module.compute.bastion_ip_publica} deploy@<ip_privada_del_nodo>"
}
