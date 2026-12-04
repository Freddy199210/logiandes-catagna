# Salida temporal a Internet para aprovisionar las subredes privadas SIN NAT Gateway (capa gratuita).
# Con salida_temporal = true el bastión hace de instancia NAT: las tablas de rutas de aplicación y de
# datos reciben 0.0.0.0/0 hacia su interfaz y los grupos de seguridad permiten 80/443 de salida.
# Terminada la instalación se aplica salida_temporal = false: rutas y reglas desaparecen y la subred
# de datos vuelve a tener solo la ruta local y el endpoint de S3 (se verifica en las evidencias).

locals {
  salida_puertos = var.salida_temporal ? toset(["80", "443"]) : toset([])
  salida_origen = { for k, v in {
    app          = module.network.grupos_seguridad.app
    datos        = module.network.grupos_seguridad.datos
    restauracion = module.datos.grupo_seguridad_restauracion
    almacen      = module.almacen.grupos_seguridad.almacen
    kms          = module.almacen.grupos_seguridad.kms
  } : k => v if var.salida_temporal }
  salida_reglas = { for par in setproduct(keys(local.salida_origen), local.salida_puertos) : "${par[0]}-${par[1]}" => {
    sg     = local.salida_origen[par[0]]
    puerto = tonumber(par[1])
  } }
}

resource "aws_route" "salida_temporal" {
  for_each               = { for k, v in module.network.tablas_rutas : k => v if var.salida_temporal }
  route_table_id         = each.value
  destination_cidr_block = "0.0.0.0/0"
  network_interface_id   = module.compute.bastion_eni
}

# Subredes privadas -> Internet (80/443)
resource "aws_vpc_security_group_egress_rule" "salida_temporal" {
  for_each          = local.salida_reglas
  security_group_id = each.value.sg
  description       = "Temporal: paquetes durante el aprovisionamiento"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = each.value.puerto
  to_port           = each.value.puerto
}

# Bastión: recibe ese tráfico de las subredes privadas y lo reenvía a Internet
resource "aws_vpc_security_group_ingress_rule" "bastion_nat" {
  for_each                     = local.salida_reglas
  security_group_id            = module.network.grupos_seguridad.bastion
  description                  = "Temporal: NAT para ${each.key}"
  referenced_security_group_id = each.value.sg
  ip_protocol                  = "tcp"
  from_port                    = each.value.puerto
  to_port                      = each.value.puerto
}

resource "aws_vpc_security_group_egress_rule" "bastion_nat" {
  for_each          = local.salida_puertos
  security_group_id = module.network.grupos_seguridad.bastion
  description       = "Temporal: NAT hacia Internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.value)
  to_port           = tonumber(each.value)
}
