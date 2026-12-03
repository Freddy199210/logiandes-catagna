output "vpc_id" {
  description = "Identificador de la VPC."
  value       = aws_vpc.this.id
}

output "zonas" {
  description = "Zonas de disponibilidad usadas, en el mismo orden que las listas de subredes."
  value       = var.zonas
}

output "subredes_publicas" {
  description = "IDs de las subredes públicas (una por zona), para el balanceador y el bastión."
  value       = [for z in var.zonas : aws_subnet.publica[z].id]
}

output "subred_publica" {
  description = "ID de la subred pública de la primera zona (bastión)."
  value       = aws_subnet.publica[var.zonas[0]].id
}

output "subredes_app" {
  description = "IDs de las subredes privadas de aplicación (una por zona)."
  value       = [for z in var.zonas : aws_subnet.app[z].id]
}

output "subredes_datos" {
  description = "IDs de las subredes de datos sin salida a Internet, en el orden de zonas_datos."
  value       = [for z in local.lista_zonas_datos : aws_subnet.datos[z].id]
}

output "zonas_datos" {
  description = "Zonas de las subredes de datos, en el mismo orden que subredes_datos."
  value       = local.lista_zonas_datos
}

output "tablas_rutas" {
  description = "IDs de las tablas de rutas privadas (para la salida temporal de aprovisionamiento)."
  value = {
    app   = aws_route_table.app.id
    datos = aws_route_table.datos.id
  }
}

output "prefijo_s3" {
  description = "Lista de prefijos administrada de S3 (endpoint de puerta de enlace), o null si no se creó."
  value       = var.endpoint_s3 ? aws_vpc_endpoint.s3[0].prefix_list_id : null
}

output "cidrs" {
  description = "CIDR de cada subred, por capa y zona."
  value = {
    publica = { for z, s in aws_subnet.publica : z => s.cidr_block }
    app     = { for z, s in aws_subnet.app : z => s.cidr_block }
    datos   = { for z, s in aws_subnet.datos : z => s.cidr_block }
  }
}

output "grupos_seguridad" {
  description = "IDs de los grupos de seguridad por rol."
  value = {
    alb     = aws_security_group.alb.id
    bastion = aws_security_group.bastion.id
    app     = aws_security_group.app.id
    datos   = aws_security_group.datos.id
  }
}

output "nat_habilitada" {
  description = "Indica si las subredes de aplicación tienen salida a Internet por NAT."
  value       = var.habilitar_nat
}
