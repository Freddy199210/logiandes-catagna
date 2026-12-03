output "lb_dns" {
  description = "Nombre DNS público del balanceador (punto de entrada de los usuarios)."
  value       = aws_lb.this.dns_name
}

output "lb_url" {
  description = "URL del servicio de prueba a través del balanceador."
  value       = "http://${aws_lb.this.dns_name}/"
}

output "target_group_arn" {
  description = "ARN del grupo de destino (para consultar la salud de los nodos)."
  value       = aws_lb_target_group.app.arn
}

output "nodos" {
  description = "Nodos de aplicación: zona, IP privada e ID de instancia."
  value = {
    for k, n in module.nodo : k => {
      zona       = n.zona
      ip_privada = n.ip_privada
      id         = n.id
    }
  }
}

output "bastion_ip_publica" {
  description = "IP pública del bastión (SSH solo desde admin_cidr)."
  value       = aws_instance.bastion.public_ip
}

output "bastion_eni" {
  description = "Interfaz de red principal del bastión (destino de la ruta de salida temporal)."
  value       = aws_instance.bastion.primary_network_interface_id
}

output "bastion_ip_privada" {
  description = "IP privada del bastión."
  value       = aws_instance.bastion.private_ip
}

output "tiempo_retiro_esperado_s" {
  description = "Tiempo esperado para retirar un nodo caído: interval × unhealthy_threshold."
  value       = var.health_check.interval * var.health_check.unhealthy_threshold
}
