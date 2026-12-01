# Entorno dev de LogiAndes: compone los módulos de red y cómputo.

data "aws_availability_zones" "disponibles" {
  state = "available"
}

locals {
  nombre = "logiandes-dev"
  zonas  = slice(sort(data.aws_availability_zones.disponibles.names), 0, 2) # p. ej. sa-east-1a y sa-east-1b
}

module "network" {
  source        = "../../modules/network"
  nombre        = local.nombre
  cidr          = "10.0.0.0/16"
  zonas         = local.zonas
  admin_cidr    = var.admin_cidr # IP pública del administrador (/32)
  habilitar_nat = var.habilitar_nat
}

module "compute" {
  source            = "../../modules/compute"
  nombre            = local.nombre
  vpc_id            = module.network.vpc_id
  zonas             = module.network.zonas
  subredes_app      = module.network.subredes_app # una por zona
  subredes_publicas = module.network.subredes_publicas
  grupos_seguridad = {
    alb     = module.network.grupos_seguridad.alb
    bastion = module.network.grupos_seguridad.bastion
    app     = module.network.grupos_seguridad.app
  }
  nodos_por_zona  = var.nodos_por_zona # ≥ 2 nodos en total
  tipo_instancia  = var.tipo_instancia
  ssh_public_key  = file(pathexpand(var.ssh_public_key_path)) # nunca la clave privada
  cloud_init_ruta = "${path.module}/cloud-init.yaml"
  health_check    = { path = "/healthz", interval = 10, unhealthy_threshold = 2, healthy_threshold = 2, timeout = 3 }
}
