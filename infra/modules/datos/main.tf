# Módulo datos (Tarea 3): clúster PostgreSQL gestionado por Patroni con etcd de tres miembros,
# uno por zona en la subred de datos, más un nodo aislado para la restauración PITR.
# La configuración (Patroni, etcd, pgBackRest, systemd) vive en la carpeta data/ del repositorio;
# este módulo solo la renderiza con las IPs y la entrega por cloud-init. Ningún secreto viaja en
# user_data: los nodos los leen al arrancar desde Parameter Store con su rol de IAM (secretos.tf).

data "aws_region" "actual" {}

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

locals {
  region      = data.aws_region.actual.region
  prefijo_ssm = "/${replace(var.nombre, "-", "/")}/datos" # p. ej. /logiandes/dev/datos

  # pg-a, pg-b, pg-c: un miembro por subred de datos (num_miembros), con IP fija (.10) para etcd, TLS y HAProxy
  miembros = {
    for i, subred in slice(var.subredes_datos, 0, var.num_miembros) :
    format("pg-%s", substr("abc", i, 1)) => {
      subred = subred
      zona   = var.zonas_datos[i]
      ip     = cidrhost(var.cidrs_datos[i], 10)
    }
  }
  ips_miembros = [for m in values(local.miembros) : m.ip]

  restauracion = {
    subred = var.subredes_datos[1]
    zona   = var.zonas_datos[1]
    ip     = cidrhost(var.cidrs_datos[1], 20)
  }

  # Archivos estáticos que se copian tal cual en todos los nodos
  scripts = {
    instalar = file("${var.dir_config}/scripts/nodo/instalar-nodo.sh")
    secretos = file("${var.dir_config}/scripts/nodo/obtener-secretos.py")
    respaldo = file("${var.dir_config}/scripts/nodo/respaldo.sh")
  }
  systemd = {
    patroni         = file("${var.dir_config}/systemd/logiandes-patroni.service")
    respaldo        = file("${var.dir_config}/systemd/logiandes-respaldo@.service")
    timer_completo  = file("${var.dir_config}/systemd/logiandes-respaldo-completo.timer")
    timer_diferente = file("${var.dir_config}/systemd/logiandes-respaldo-diferencial.timer")
  }

  pgbackrest = templatefile("${var.dir_config}/pgbackrest/pgbackrest.conf.tftpl", {
    bucket     = aws_s3_bucket.respaldos.bucket
    region     = local.region
    version_pg = var.version_pg
    completos  = var.retencion.completos
    diferenc   = var.retencion.diferenciales
  })
}

# ---------------------------------------------------------------------------
# Miembros del clúster (PostgreSQL + Patroni + etcd)
# ---------------------------------------------------------------------------
resource "aws_instance" "miembro" {
  for_each = local.miembros

  ami                         = data.aws_ssm_parameter.ubuntu.value
  instance_type               = var.tipo_instancia
  subnet_id                   = each.value.subred
  private_ip                  = each.value.ip
  vpc_security_group_ids      = [var.grupo_seguridad_datos]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.miembro.name
  user_data_replace_on_change = true

  user_data_base64 = base64gzip(templatefile(var.cloud_init_ruta, {
    nodo           = each.key
    rol            = "miembro"
    zona           = each.value.zona
    region         = local.region
    prefijo_ssm    = local.prefijo_ssm
    ssh_public_key = trimspace(var.ssh_public_key)
    scripts        = local.scripts
    systemd        = local.systemd
    pgbackrest     = local.pgbackrest
    patroni = templatefile("${var.dir_config}/patroni/patroni.yml.tftpl", {
      nodo        = each.key
      ip          = each.value.ip
      miembros    = local.ips_miembros
      cidrs_app   = var.cidrs_app
      cidrs_datos = var.cidrs_datos
      version_pg  = var.version_pg
    })
    etcd = templatefile("${var.dir_config}/etcd/etcd.env.tftpl", {
      nodo     = each.key
      ip       = each.value.ip
      miembros = { for k, m in local.miembros : k => m.ip }
    })
  }))

  metadata_options {
    http_tokens                 = "required" # IMDSv2 (pgBackRest obtiene las credenciales del rol por IMDS)
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 10
  }

  tags = merge(var.etiquetas, { Name = "${var.nombre}-${each.key}", Rol = "datos", Zona = each.value.zona })

  depends_on = [aws_ssm_parameter.secreto, aws_ssm_parameter.tls_ca, aws_ssm_parameter.tls_crt, aws_ssm_parameter.tls_key]

  lifecycle {
    ignore_changes = [ami]
  }
}

# ---------------------------------------------------------------------------
# Nodo de restauración PITR: aislado del clúster (grupo de seguridad propio, sin acceso
# al puerto 5432 de los miembros) y con permiso de solo lectura sobre el repositorio.
# ---------------------------------------------------------------------------
resource "aws_security_group" "restauracion" {
  name        = "${var.nombre}-sg-restauracion"
  description = "Nodo aislado de restauracion PITR: SSH desde el bastion y S3 por el endpoint"
  vpc_id      = var.vpc_id
  tags        = merge(var.etiquetas, { Name = "${var.nombre}-sg-restauracion" })
}

resource "aws_vpc_security_group_ingress_rule" "restauracion_ssh" {
  security_group_id            = aws_security_group.restauracion.id
  description                  = "SSH solo desde el bastion"
  referenced_security_group_id = var.grupo_seguridad_bastion
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_egress_rule" "restauracion_s3" {
  security_group_id = aws_security_group.restauracion.id
  description       = "Lectura del repositorio de pgBackRest por el endpoint de S3"
  prefix_list_id    = var.prefijo_s3
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# El bastión necesita salida SSH hacia este grupo (ProxyJump)
resource "aws_vpc_security_group_egress_rule" "bastion_a_restauracion" {
  security_group_id            = var.grupo_seguridad_bastion
  description                  = "Administracion del nodo de restauracion (ProxyJump)"
  referenced_security_group_id = aws_security_group.restauracion.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_instance" "restauracion" {
  count = var.crear_restauracion ? 1 : 0

  ami                         = data.aws_ssm_parameter.ubuntu.value
  instance_type               = var.tipo_instancia
  subnet_id                   = local.restauracion.subred
  private_ip                  = local.restauracion.ip
  vpc_security_group_ids      = [aws_security_group.restauracion.id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.restauracion.name
  user_data_replace_on_change = true

  user_data_base64 = base64gzip(templatefile(var.cloud_init_ruta, {
    nodo           = "pg-restauracion"
    rol            = "restauracion"
    zona           = local.restauracion.zona
    region         = local.region
    prefijo_ssm    = local.prefijo_ssm
    ssh_public_key = trimspace(var.ssh_public_key)
    scripts        = local.scripts
    systemd        = local.systemd
    pgbackrest     = local.pgbackrest
    patroni        = ""
    etcd           = ""
  }))

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 10
  }

  tags = merge(var.etiquetas, { Name = "${var.nombre}-pg-restauracion", Rol = "restauracion", Zona = local.restauracion.zona })

  depends_on = [aws_ssm_parameter.secreto]

  lifecycle {
    ignore_changes = [ami]
  }
}
