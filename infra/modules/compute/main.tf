# Módulo compute: nodos de aplicación redundantes (uno o más por zona), bastión
# como único punto de acceso administrativo y balanceador con health checks.

locals {
  # nodo-a-1, nodo-b-1, ... : una entrada por nodo, repartidos entre las zonas
  nodos = merge([
    for i, subred in var.subredes_app : {
      for n in range(var.nodos_por_zona) :
      format("nodo-%s-%d", substr("abcdefgh", i, 1), n + 1) => {
        subred = subred
        zona   = var.zonas[i]
      }
    }
  ]...)
}

# Ubuntu Server 24.04 LTS oficial de Canonical (parámetro público de SSM, válido en todas las regiones)
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

# ---------------------------------------------------------------------------
# Nodos de aplicación: un submódulo por nodo (instancia + registro en el balanceador)
# ---------------------------------------------------------------------------
module "nodo" {
  source   = "./nodo"
  for_each = local.nodos

  nombre           = "${var.nombre}-${each.key}"
  zona             = each.value.zona
  ami              = data.aws_ssm_parameter.ubuntu.value
  tipo_instancia   = var.tipo_instancia
  subred           = each.value.subred
  grupo_seguridad  = var.grupos_seguridad.app
  target_group_arn = aws_lb_target_group.app.arn
  puerto_app       = var.puerto_app
  etiquetas        = var.etiquetas

  user_data = templatefile(var.cloud_init_ruta, {
    nodo           = each.key
    zona           = each.value.zona
    rol            = "app"
    puerto         = var.puerto_app
    ssh_public_key = trimspace(var.ssh_public_key)
  })
}
# ---------------------------------------------------------------------------
# Bastión (única máquina con SSH expuesto, solo a la IP del administrador)
# ---------------------------------------------------------------------------
resource "aws_instance" "bastion" {
  ami                         = data.aws_ssm_parameter.ubuntu.value
  instance_type               = var.tipo_instancia
  subnet_id                   = var.subredes_publicas[0]
  vpc_security_group_ids      = [var.grupos_seguridad.bastion]
  associate_public_ip_address = true
  user_data_replace_on_change = true
  # Tarea 3: el bastión puede actuar como instancia NAT temporal (capa gratuita, sin NAT Gateway)
  source_dest_check = !var.bastion_nat

  user_data = templatefile(var.cloud_init_ruta, {
    nodo           = "bastion"
    zona           = var.zonas[0]
    rol            = "bastion"
    puerto         = var.puerto_app
    ssh_public_key = trimspace(var.ssh_public_key)
  })

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = merge(var.etiquetas, { Name = "${var.nombre}-bastion", Rol = "bastion" })

  lifecycle {
    ignore_changes = [ami]
  }
}

# ---------------------------------------------------------------------------
# Balanceador de aplicaciones con health checks
# ---------------------------------------------------------------------------
resource "aws_lb" "this" {
  name                       = "${var.nombre}-alb"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = var.subredes_publicas
  security_groups            = [var.grupos_seguridad.alb]
  drop_invalid_header_fields = true
  tags                       = merge(var.etiquetas, { Name = "${var.nombre}-alb" })
}

resource "aws_lb_target_group" "app" {
  name                 = "${var.nombre}-tg-app"
  vpc_id               = var.vpc_id
  port                 = var.puerto_app
  protocol             = "HTTP"
  target_type          = "instance"
  deregistration_delay = var.retiro_conexiones

  health_check {
    enabled             = true
    path                = var.health_check.path
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = var.health_check.interval
    timeout             = var.health_check.timeout
    unhealthy_threshold = var.health_check.unhealthy_threshold
    healthy_threshold   = var.health_check.healthy_threshold
  }

  tags = merge(var.etiquetas, { Name = "${var.nombre}-tg-app" })
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}
