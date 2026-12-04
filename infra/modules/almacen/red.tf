# Grupos de seguridad del almacenamiento (mínimo privilegio, denegar todo lo demás):
#   sg-almacen  MinIO: 9000 (S3 sobre TLS) entre nodos y desde aplicación, datos y restauración
#   sg-kms      KES: 7373 (mTLS) solo desde MinIO. Vault (8200) escucha solo en el propio nodo.
#   Ambos: SSH solo desde el bastión.

resource "aws_security_group" "almacen" {
  name        = "${var.nombre}-sg-almacen"
  description = "MinIO: S3 sobre TLS desde aplicacion, datos y restauracion"
  vpc_id      = var.vpc_id
  tags        = merge(var.etiquetas, { Name = "${var.nombre}-sg-almacen" })
}

resource "aws_security_group" "kms" {
  name        = "${var.nombre}-sg-kms"
  description = "KES: mTLS solo desde MinIO; Vault solo local"
  vpc_id      = var.vpc_id
  tags        = merge(var.etiquetas, { Name = "${var.nombre}-sg-kms" })
}

locals {
  clientes_s3 = {
    almacen      = aws_security_group.almacen.id
    app          = var.grupos_seguridad.app
    datos        = var.grupos_seguridad.datos
    restauracion = var.grupos_seguridad.restauracion
  }
}

# Clientes -> MinIO 9000
resource "aws_vpc_security_group_ingress_rule" "s3" {
  for_each                     = local.clientes_s3
  security_group_id            = aws_security_group.almacen.id
  description                  = "S3 TLS desde ${each.key}"
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = 9000
  to_port                      = 9000
}

resource "aws_vpc_security_group_egress_rule" "s3" {
  for_each                     = local.clientes_s3
  security_group_id            = each.value
  description                  = "S3 TLS hacia MinIO"
  referenced_security_group_id = aws_security_group.almacen.id
  ip_protocol                  = "tcp"
  from_port                    = 9000
  to_port                      = 9000
}

# MinIO -> KES 7373 (mTLS)
resource "aws_vpc_security_group_egress_rule" "minio_a_kes" {
  security_group_id            = aws_security_group.almacen.id
  description                  = "KES mTLS"
  referenced_security_group_id = aws_security_group.kms.id
  ip_protocol                  = "tcp"
  from_port                    = 7373
  to_port                      = 7373
}

resource "aws_vpc_security_group_ingress_rule" "kes_desde_minio" {
  security_group_id            = aws_security_group.kms.id
  description                  = "KES mTLS solo desde MinIO"
  referenced_security_group_id = aws_security_group.almacen.id
  ip_protocol                  = "tcp"
  from_port                    = 7373
  to_port                      = 7373
}

# Bastión -> SSH
resource "aws_vpc_security_group_ingress_rule" "ssh" {
  for_each                     = { almacen = aws_security_group.almacen.id, kms = aws_security_group.kms.id }
  security_group_id            = each.value
  description                  = "SSH solo desde el bastion"
  referenced_security_group_id = var.grupos_seguridad.bastion
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_egress_rule" "bastion_ssh" {
  for_each                     = { almacen = aws_security_group.almacen.id, kms = aws_security_group.kms.id }
  security_group_id            = var.grupos_seguridad.bastion
  description                  = "Administracion de ${each.key} (ProxyJump)"
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}
