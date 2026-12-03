# Módulo network: VPC segmentada en subredes pública, de aplicación y de datos,
# más los grupos de seguridad que implementan la matriz de flujos de mínimo privilegio.

locals {
  # índice de cada zona -> desplazamiento del /24 dentro de la VPC
  zonas = { for i, z in var.zonas : z => i }
  letra = { for i, z in var.zonas : z => substr("abcdefgh", i, 1) }
  # Tarea 3: la capa de datos puede usar más zonas que la de aplicación (quórum de etcd en 3 zonas)
  lista_zonas_datos = coalesce(var.zonas_datos, var.zonas)
  zonas_datos       = { for i, z in local.lista_zonas_datos : z => i }
  letra_datos       = { for i, z in local.lista_zonas_datos : z => substr("abcdefgh", i, 1) }
}

resource "aws_vpc" "this" {
  cidr_block           = var.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(var.etiquetas, { Name = "${var.nombre}-vpc" })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.etiquetas, { Name = "${var.nombre}-igw" })
}

# ---------------------------------------------------------------------------
# Subredes (una de cada tipo por zona)
# ---------------------------------------------------------------------------
resource "aws_subnet" "publica" {
  for_each                = local.zonas
  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = cidrsubnet(var.cidr, 8, each.value) # 10.0.0.0/24, 10.0.1.0/24
  map_public_ip_on_launch = false
  tags                    = merge(var.etiquetas, { Name = "${var.nombre}-publica-${local.letra[each.key]}", Capa = "publica" })
}

resource "aws_subnet" "app" {
  for_each          = local.zonas
  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.cidr, 8, 10 + each.value) # 10.0.10.0/24, 10.0.11.0/24
  tags              = merge(var.etiquetas, { Name = "${var.nombre}-app-${local.letra[each.key]}", Capa = "aplicacion" })
}

resource "aws_subnet" "datos" {
  for_each          = local.zonas_datos
  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.cidr, 8, 20 + each.value) # 10.0.20.0/24, 10.0.21.0/24, 10.0.22.0/24
  tags              = merge(var.etiquetas, { Name = "${var.nombre}-datos-${local.letra_datos[each.key]}", Capa = "datos" })
}

# ---------------------------------------------------------------------------
# Enrutamiento
# ---------------------------------------------------------------------------
resource "aws_route_table" "publica" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.etiquetas, { Name = "${var.nombre}-rt-publica" })
}

resource "aws_route" "publica_internet" {
  route_table_id         = aws_route_table.publica.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "publica" {
  for_each       = aws_subnet.publica
  subnet_id      = each.value.id
  route_table_id = aws_route_table.publica.id
}

# Aplicación: sin ruta a Internet salvo que se habilite la NAT
resource "aws_route_table" "app" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.etiquetas, { Name = "${var.nombre}-rt-app" })
}

resource "aws_eip" "nat" {
  count  = var.habilitar_nat ? 1 : 0
  domain = "vpc"
  tags   = merge(var.etiquetas, { Name = "${var.nombre}-eip-nat" })
}

resource "aws_nat_gateway" "this" {
  count         = var.habilitar_nat ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.publica[var.zonas[0]].id
  tags          = merge(var.etiquetas, { Name = "${var.nombre}-nat" })
  depends_on    = [aws_internet_gateway.this]
}

resource "aws_route" "app_nat" {
  count                  = var.habilitar_nat ? 1 : 0
  route_table_id         = aws_route_table.app.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[0].id
}

resource "aws_route_table_association" "app" {
  for_each       = aws_subnet.app
  subnet_id      = each.value.id
  route_table_id = aws_route_table.app.id
}

# Datos: solo ruta local y endpoint de S3. La salida a Internet únicamente puede añadirse de forma
# temporal desde el entorno (variable salida_temporal) para instalar paquetes, y se retira después.
resource "aws_route_table" "datos" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.etiquetas, { Name = "${var.nombre}-rt-datos" })
}

resource "aws_route_table_association" "datos" {
  for_each       = aws_subnet.datos
  subnet_id      = each.value.id
  route_table_id = aws_route_table.datos.id
}

# Endpoint de puerta de enlace para S3 (sin costo): el repositorio de pgBackRest se alcanza
# desde la subred de datos sin ruta a Internet (Tarea 3).
data "aws_region" "actual" {}

resource "aws_vpc_endpoint" "s3" {
  count             = var.endpoint_s3 ? 1 : 0
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.actual.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.datos.id]
  tags              = merge(var.etiquetas, { Name = "${var.nombre}-vpce-s3" })
}

# ---------------------------------------------------------------------------
# Grupos de seguridad (denegar todo por defecto; solo los flujos de la matriz)
# El proveedor elimina la regla de salida "allow all" que AWS crea por defecto.
# ---------------------------------------------------------------------------
resource "aws_security_group" "alb" {
  name        = "${var.nombre}-sg-alb"
  description = "Balanceador: HTTP/HTTPS desde Internet"
  vpc_id      = aws_vpc.this.id
  tags        = merge(var.etiquetas, { Name = "${var.nombre}-sg-alb" })
}

resource "aws_security_group" "bastion" {
  name        = "${var.nombre}-sg-bastion"
  description = "Bastion: SSH solo desde la IP del administrador"
  vpc_id      = aws_vpc.this.id
  tags        = merge(var.etiquetas, { Name = "${var.nombre}-sg-bastion" })
}

resource "aws_security_group" "app" {
  name        = "${var.nombre}-sg-app"
  description = "Nodos de aplicacion: trafico del balanceador y SSH del bastion"
  vpc_id      = aws_vpc.this.id
  tags        = merge(var.etiquetas, { Name = "${var.nombre}-sg-app" })
}

resource "aws_security_group" "datos" {
  name        = "${var.nombre}-sg-datos"
  description = "Subred de datos: PostgreSQL solo desde las subredes de aplicacion"
  vpc_id      = aws_vpc.this.id
  tags        = merge(var.etiquetas, { Name = "${var.nombre}-sg-datos" })
}

# Internet -> balanceador (80 y 443)
resource "aws_vpc_security_group_ingress_rule" "alb_web" {
  for_each          = toset(["80", "443"])
  security_group_id = aws_security_group.alb.id
  description       = "Trafico de usuarios"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.value)
  to_port           = tonumber(each.value)
}

# Balanceador -> nodos (8080): trafico y health checks
resource "aws_vpc_security_group_egress_rule" "alb_a_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Trafico de aplicacion y health checks hacia los nodos"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = var.puerto_app
  to_port                      = var.puerto_app
}

resource "aws_vpc_security_group_ingress_rule" "app_desde_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "Trafico de aplicacion y health checks desde el balanceador"
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = var.puerto_app
  to_port                      = var.puerto_app
}

# Administrador (/32) -> bastión (22)
resource "aws_vpc_security_group_ingress_rule" "bastion_ssh" {
  security_group_id = aws_security_group.bastion.id
  description       = "SSH solo desde la IP del administrador"
  cidr_ipv4         = var.admin_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

# Bastión -> nodos (22): ProxyJump
resource "aws_vpc_security_group_egress_rule" "bastion_a_app" {
  security_group_id            = aws_security_group.bastion.id
  description                  = "Administracion de los nodos (ProxyJump)"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_ingress_rule" "app_ssh_desde_bastion" {
  security_group_id            = aws_security_group.app.id
  description                  = "SSH solo desde el bastion"
  referenced_security_group_id = aws_security_group.bastion.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

# Subredes de aplicación -> subred de datos (5432), reservado para la Tarea 3
resource "aws_vpc_security_group_egress_rule" "app_a_datos" {
  security_group_id            = aws_security_group.app.id
  description                  = "PostgreSQL (Tarea 3)"
  referenced_security_group_id = aws_security_group.datos.id
  ip_protocol                  = "tcp"
  from_port                    = var.puerto_datos
  to_port                      = var.puerto_datos
}

resource "aws_vpc_security_group_ingress_rule" "datos_desde_app" {
  for_each          = aws_subnet.app
  security_group_id = aws_security_group.datos.id
  description       = "PostgreSQL desde la subred de aplicacion ${each.key}"
  cidr_ipv4         = each.value.cidr_block
  ip_protocol       = "tcp"
  from_port         = var.puerto_datos
  to_port           = var.puerto_datos
}

# ---------------------------------------------------------------------------
# Tarea 3: flujos internos del clúster PostgreSQL (Patroni + etcd) y administración
# ---------------------------------------------------------------------------
locals {
  # puerto(s) -> propósito, solo entre miembros de sg-datos
  puertos_cluster = {
    "5432" = { desde = 5432, hasta = 5432, uso = "Replicacion en flujo y pg_rewind" }
    "2379" = { desde = 2379, hasta = 2380, uso = "etcd (clientes y pares)" }
    "8008" = { desde = 8008, hasta = 8008, uso = "API REST de Patroni entre miembros" }
  }
}

resource "aws_vpc_security_group_ingress_rule" "datos_cluster" {
  for_each                     = local.puertos_cluster
  security_group_id            = aws_security_group.datos.id
  description                  = each.value.uso
  referenced_security_group_id = aws_security_group.datos.id
  ip_protocol                  = "tcp"
  from_port                    = each.value.desde
  to_port                      = each.value.hasta
}

resource "aws_vpc_security_group_egress_rule" "datos_cluster" {
  for_each                     = local.puertos_cluster
  security_group_id            = aws_security_group.datos.id
  description                  = each.value.uso
  referenced_security_group_id = aws_security_group.datos.id
  ip_protocol                  = "tcp"
  from_port                    = each.value.desde
  to_port                      = each.value.hasta
}

# Nodos de aplicación (HAProxy) -> API REST de Patroni: health checks /primary y /replica
resource "aws_vpc_security_group_egress_rule" "app_a_patroni" {
  security_group_id            = aws_security_group.app.id
  description                  = "Health checks de HAProxy a Patroni"
  referenced_security_group_id = aws_security_group.datos.id
  ip_protocol                  = "tcp"
  from_port                    = 8008
  to_port                      = 8008
}

resource "aws_vpc_security_group_ingress_rule" "patroni_desde_app" {
  security_group_id            = aws_security_group.datos.id
  description                  = "Health checks de HAProxy desde los nodos de aplicacion"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 8008
  to_port                      = 8008
}

# Bastión -> nodos de datos (22): administración por ProxyJump
resource "aws_vpc_security_group_egress_rule" "bastion_a_datos" {
  security_group_id            = aws_security_group.bastion.id
  description                  = "Administracion de los nodos de datos (ProxyJump)"
  referenced_security_group_id = aws_security_group.datos.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_ingress_rule" "datos_ssh_desde_bastion" {
  security_group_id            = aws_security_group.datos.id
  description                  = "SSH solo desde el bastion"
  referenced_security_group_id = aws_security_group.bastion.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

# Datos -> S3 (443) solo a través del endpoint de puerta de enlace (lista de prefijos de S3)
resource "aws_vpc_security_group_egress_rule" "datos_a_s3" {
  count             = var.endpoint_s3 ? 1 : 0
  security_group_id = aws_security_group.datos.id
  description       = "pgBackRest hacia S3 por el endpoint de la VPC"
  prefix_list_id    = aws_vpc_endpoint.s3[0].prefix_list_id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# Nodos -> Internet (80/443) solo si existe la NAT (repositorios de paquetes)
resource "aws_vpc_security_group_egress_rule" "app_actualizaciones" {
  for_each          = var.habilitar_nat ? toset(["80", "443"]) : toset([])
  security_group_id = aws_security_group.app.id
  description       = "Actualizaciones de paquetes via NAT"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.value)
  to_port           = tonumber(each.value)
}
