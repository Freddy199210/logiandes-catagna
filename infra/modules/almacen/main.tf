# Módulo almacen (Tarea 4): MinIO distribuido (4 nodos, una unidad EBS cifrada por nodo, EC:2) con
# TLS, y un nodo de claves con HashiCorp Vault (almacenamiento raft persistente, desellado Shamir)
# y KES. MinIO cifra en reposo (SSE-KMS) con claves que KES guarda en Vault.
# La configuración vive en storage/; este módulo la renderiza y la entrega por cloud-init.
# Ningún secreto viaja en user_data: los nodos los leen de Parameter Store con su rol de IAM.

data "aws_region" "actual" {}

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

locals {
  region      = data.aws_region.actual.region
  dominio     = "datos.logiandes.local"
  prefijo_ssm = "/${replace(var.nombre, "-", "/")}/almacen" # /logiandes/dev/almacen

  # minio1..N repartidos por zona (a, b, c, a, ...) con IP fija (.30, .31, ...) para TLS y /etc/hosts
  minio = { for n in range(var.nodos_minio) : "minio${n + 1}" => {
    i  = n % 3
    ip = cidrhost(var.cidrs_datos[n % 3], 30 + floor(n / 3))
  } }
  # unidades: una por nodo y posición (minio1-d1, minio1-d2, ...), adjuntas como /dev/sdf, /dev/sdg, ...
  unidades = { for par in setproduct(keys(local.minio), range(var.unidades_nodo)) : "${par[0]}-d${par[1] + 1}" => {
    nodo   = par[0]
    device = "/dev/sd${substr("fghijklm", par[1], 1)}"
  } }
  kms = { i = 1, ip = cidrhost(var.cidrs_datos[1], 40) }

  hosts = join("\n", concat(
    [for k, v in local.minio : "${v.ip} ${k}.${local.dominio} ${k}"],
    ["${local.kms.ip} kms.${local.dominio} kms"]
  ))

  comunes = {
    region         = local.region
    prefijo_ssm    = local.prefijo_ssm
    ca_parametro   = var.ca_parametro
    ssh_public_key = trimspace(var.ssh_public_key)
    hosts          = local.hosts
    versiones      = var.versiones
    unidades       = var.unidades_nodo
  }

  instalar        = file("${var.dir_config}/scripts/nodo/instalar-almacen.sh")
  script_secretos = file("${var.dir_config}/scripts/nodo/obtener-secretos-almacen.py")

  archivos_minio = [
    { ruta = "/etc/systemd/system/minio.service", modo = "0644", contenido = file("${var.dir_config}/minio/minio.service") },
    { ruta = "/etc/default/minio", modo = "0644", contenido = templatefile("${var.dir_config}/minio/minio.env.tftpl", { dominio = local.dominio, nodos = var.nodos_minio, unidades = var.unidades_nodo }) },
  ]
  archivos_kms = [
    { ruta = "/etc/vault.d/vault.hcl", modo = "0644", contenido = templatefile("${var.dir_config}/vault/vault.hcl.tftpl", { ip = local.kms.ip }) },
    { ruta = "/etc/vault.d/politica-kes.hcl", modo = "0644", contenido = file("${var.dir_config}/vault/politica-kes.hcl") },
    { ruta = "/etc/systemd/system/vault.service", modo = "0644", contenido = file("${var.dir_config}/vault/vault.service") },
    { ruta = "/etc/kes/config.yml.plantilla", modo = "0640", contenido = file("${var.dir_config}/kes/config.yml.tmpl") },
    { ruta = "/etc/systemd/system/kes.service", modo = "0644", contenido = file("${var.dir_config}/kes/kes.service") },
  ]
}

# ---------------------------------------------------------------------------
# Nodos MinIO: instancia + unidades de datos EBS cifradas
# ---------------------------------------------------------------------------
resource "aws_instance" "minio" {
  for_each = local.minio

  ami                         = data.aws_ssm_parameter.ubuntu.value
  instance_type               = var.tipo_instancia
  subnet_id                   = var.subredes_datos[each.value.i]
  private_ip                  = each.value.ip
  vpc_security_group_ids      = [aws_security_group.almacen.id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.minio.name
  user_data_replace_on_change = true

  user_data_base64 = base64gzip(templatefile(var.cloud_init_ruta, merge(local.comunes, {
    nodo     = each.key
    rol      = "minio"
    zona     = var.zonas_datos[each.value.i]
    instalar = local.instalar
    secretos = local.script_secretos
    archivos = local.archivos_minio
  })))

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = merge(var.etiquetas, { Name = "${var.nombre}-${each.key}", Rol = "almacen", Zona = var.zonas_datos[each.value.i] })

  depends_on = [aws_ssm_parameter.secreto, aws_ssm_parameter.tls_crt, aws_ssm_parameter.tls_key]

  lifecycle {
    ignore_changes = [ami]
  }
}

resource "aws_ebs_volume" "unidad" {
  for_each          = local.unidades
  availability_zone = var.zonas_datos[local.minio[each.value.nodo].i]
  size              = var.tam_unidad_gb
  type              = "gp3"
  encrypted         = true
  tags              = merge(var.etiquetas, { Name = "${var.nombre}-${each.key}", Rol = "almacen", Nodo = each.value.nodo })
}

resource "aws_volume_attachment" "unidad" {
  for_each                       = local.unidades
  device_name                    = each.value.device
  volume_id                      = aws_ebs_volume.unidad[each.key].id
  instance_id                    = aws_instance.minio[each.value.nodo].id
  stop_instance_before_detaching = true
}

# ---------------------------------------------------------------------------
# Nodo de claves: Vault (raft en disco, TLS, desellado Shamir 2 de 3) + KES
# ---------------------------------------------------------------------------
resource "aws_instance" "kms" {
  ami                         = data.aws_ssm_parameter.ubuntu.value
  instance_type               = var.tipo_instancia
  subnet_id                   = var.subredes_datos[local.kms.i]
  private_ip                  = local.kms.ip
  vpc_security_group_ids      = [aws_security_group.kms.id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.kms.name
  user_data_replace_on_change = true

  user_data_base64 = base64gzip(templatefile(var.cloud_init_ruta, merge(local.comunes, {
    nodo     = "kms"
    rol      = "kms"
    zona     = var.zonas_datos[local.kms.i]
    instalar = local.instalar
    secretos = local.script_secretos
    archivos = local.archivos_kms
  })))

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = merge(var.etiquetas, { Name = "${var.nombre}-kms", Rol = "claves", Zona = var.zonas_datos[local.kms.i] })

  depends_on = [aws_ssm_parameter.secreto, aws_ssm_parameter.tls_crt, aws_ssm_parameter.tls_key]

  lifecycle {
    ignore_changes = [ami]
  }
}
