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

output "tiempo_retiro_esperado_s" {
  description = "Tiempo esperado para retirar un nodo caído (interval × unhealthy_threshold)."
  value       = module.compute.tiempo_retiro_esperado_s
}

output "ssh_ejemplo" {
  description = "Cómo entrar a un nodo a través del bastión (ProxyJump)."
  value       = "ssh -i ~/.ssh/logiandes_ed25519 -J deploy@${module.compute.bastion_ip_publica} deploy@<ip_privada_del_nodo>"
}
