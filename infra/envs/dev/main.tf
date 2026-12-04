# Entorno dev de LogiAndes: compone los módulos de red, cómputo, PKI, datos (Tarea 3) y almacenamiento (Tarea 4).

data "aws_availability_zones" "disponibles" {
  state = "available"
}

locals {
  nombre      = "logiandes-dev"
  zonas       = slice(sort(data.aws_availability_zones.disponibles.names), 0, 2) # us-east-2a y us-east-2b
  zonas_datos = slice(sort(data.aws_availability_zones.disponibles.names), 0, 3) # + us-east-2c (quórum de etcd)
}

module "network" {
  source        = "../../modules/network"
  nombre        = local.nombre
  cidr          = "10.0.0.0/16"
  zonas         = local.zonas
  zonas_datos   = local.zonas_datos
  admin_cidr    = var.admin_cidr # IP pública del administrador (/32)
  habilitar_nat = var.habilitar_nat
  endpoint_s3   = true # gratuito: S3 accesible desde la subred de datos sin Internet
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
  bastion_nat     = var.salida_temporal
}

module "pki" {
  source  = "../../modules/pki"
  entorno = "dev"
}

module "datos" {
  source                  = "../../modules/datos"
  nombre                  = local.nombre
  vpc_id                  = module.network.vpc_id
  zonas_datos             = module.network.zonas_datos
  subredes_datos          = module.network.subredes_datos
  cidrs_datos             = [for z in module.network.zonas_datos : module.network.cidrs.datos[z]]
  cidrs_app               = [for z in module.network.zonas : module.network.cidrs.app[z]]
  grupo_seguridad_datos   = module.network.grupos_seguridad.datos
  grupo_seguridad_bastion = module.network.grupos_seguridad.bastion
  prefijo_s3              = module.network.prefijo_s3
  tipo_instancia          = var.tipo_instancia
  ssh_public_key          = file(pathexpand(var.ssh_public_key_path))
  cloud_init_ruta         = "${path.module}/cloud-init-datos.yaml"
  dir_config              = "${path.module}/../../../data"
  version_pg              = 17
  retencion               = { completos = 2, diferenciales = 7 }
  crear_restauracion      = var.crear_restauracion
  num_miembros            = var.miembros_pg
  ca_cert_pem             = module.pki.ca_cert_pem
  ca_key_pem              = module.pki.ca_key_pem
}

module "almacen" {
  source         = "../../modules/almacen"
  nombre         = local.nombre
  vpc_id         = module.network.vpc_id
  zonas_datos    = module.network.zonas_datos
  subredes_datos = module.network.subredes_datos
  cidrs_datos    = [for z in module.network.zonas_datos : module.network.cidrs.datos[z]]
  grupos_seguridad = {
    app          = module.network.grupos_seguridad.app
    datos        = module.network.grupos_seguridad.datos
    restauracion = module.datos.grupo_seguridad_restauracion
    bastion      = module.network.grupos_seguridad.bastion
  }
  tipo_instancia  = var.tipo_instancia
  tam_unidad_gb   = 10
  nodos_minio     = 2 # 2 nodos x 2 unidades = 4 unidades EC:2 (la cuota de 16 vCPU de la cuenta admite 8 instancias)
  unidades_nodo   = 2
  ssh_public_key  = file(pathexpand(var.ssh_public_key_path))
  cloud_init_ruta = "${path.module}/cloud-init-almacen.yaml"
  dir_config      = "${path.module}/../../../storage"
  ca_cert_pem     = module.pki.ca_cert_pem
  ca_key_pem      = module.pki.ca_key_pem
  ca_parametro    = module.pki.ca_parametro
  versiones = {
    minio = "RELEASE.2025-09-07T16-13-09Z" # última publicación con binarios oficiales en GitHub (ADR-0006)
    mc    = "RELEASE.2025-08-13T08-35-41Z"
    kes   = "2025-03-12T09-35-18Z"
    vault = "2.2.2"
  }
}
