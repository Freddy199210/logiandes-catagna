# Submódulo nodo: una instancia de aplicación y su registro en el balanceador.
# Encapsular ambos recursos por nodo aísla el radio de impacto: destruir o recrear
# un nodo (tofu destroy -target=module.compute.module.nodo["nodo-b-1"]) no toca
# los registros de los demás nodos en el grupo de destino.

terraform {
  required_version = ">= 1.8"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.50, < 7.0"
    }
  }
}

variable "nombre" {
  description = "Nombre completo de la instancia (etiqueta Name)."
  type        = string
}

variable "zona" {
  description = "Zona de disponibilidad del nodo."
  type        = string
}

variable "ami" {
  description = "AMI de la instancia."
  type        = string
}

variable "tipo_instancia" {
  description = "Tipo de instancia EC2."
  type        = string
}

variable "subred" {
  description = "Subred privada de aplicación de la zona."
  type        = string
}

variable "grupo_seguridad" {
  description = "Grupo de seguridad de los nodos de aplicación."
  type        = string
}

variable "user_data" {
  description = "cloud-init ya renderizado para este nodo."
  type        = string
}

variable "target_group_arn" {
  description = "Grupo de destino del balanceador en el que se registra el nodo."
  type        = string
}

variable "puerto_app" {
  description = "Puerto del servicio HTTP."
  type        = number
}

variable "etiquetas" {
  description = "Etiquetas adicionales."
  type        = map(string)
  default     = {}
}

resource "aws_instance" "this" {
  ami                         = var.ami
  instance_type               = var.tipo_instancia
  subnet_id                   = var.subred
  vpc_security_group_ids      = [var.grupo_seguridad]
  associate_public_ip_address = false
  user_data                   = var.user_data
  user_data_replace_on_change = true

  metadata_options {
    http_tokens   = "required" # IMDSv2
    http_endpoint = "enabled"
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = merge(var.etiquetas, { Name = var.nombre, Rol = "app", Zona = var.zona })

  lifecycle {
    ignore_changes = [ami] # no reemplazar nodos cada vez que Canonical publica una imagen nueva
  }
}

resource "aws_lb_target_group_attachment" "this" {
  target_group_arn = var.target_group_arn
  target_id        = aws_instance.this.id
  port             = var.puerto_app
}

output "id" {
  description = "ID de la instancia."
  value       = aws_instance.this.id
}

output "ip_privada" {
  description = "IP privada de la instancia."
  value       = aws_instance.this.private_ip
}

output "zona" {
  description = "Zona de disponibilidad de la instancia."
  value       = aws_instance.this.availability_zone
}
