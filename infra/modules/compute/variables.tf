variable "nombre" {
  description = "Prefijo para nombrar y etiquetar los recursos (p. ej. logiandes-dev)."
  type        = string
}

variable "vpc_id" {
  description = "VPC donde se crea el grupo de destino del balanceador."
  type        = string
}

variable "zonas" {
  description = "Zonas de disponibilidad, en el mismo orden que subredes_app."
  type        = list(string)
}

variable "subredes_app" {
  description = "Subredes privadas de aplicación (una por zona). Los nodos se reparten entre ellas."
  type        = list(string)

  validation {
    condition     = length(var.subredes_app) >= 2
    error_message = "Se requieren al menos dos subredes de aplicación en zonas distintas."
  }
}

variable "subredes_publicas" {
  description = "Subredes públicas (una por zona) para el balanceador; el bastión usa la primera."
  type        = list(string)

  validation {
    condition     = length(var.subredes_publicas) >= 2
    error_message = "El balanceador necesita subredes públicas en al menos dos zonas."
  }
}

variable "grupos_seguridad" {
  description = "IDs de los grupos de seguridad por rol (alb, bastion, app), creados por el módulo network."
  type = object({
    alb     = string
    bastion = string
    app     = string
  })
}

variable "nodos_por_zona" {
  description = "Número de nodos de aplicación por zona (el total es nodos_por_zona × número de zonas)."
  type        = number
  default     = 1

  validation {
    condition     = var.nodos_por_zona >= 1 && var.nodos_por_zona <= 3
    error_message = "nodos_por_zona debe estar entre 1 y 3."
  }
}

variable "tipo_instancia" {
  description = "Tipo de instancia EC2 para los nodos y el bastión (elegible para la capa gratuita)."
  type        = string
  default     = "t3.micro"
}

variable "ssh_public_key" {
  description = "Contenido de la clave pública SSH autorizada para el usuario deploy (nunca la privada)."
  type        = string

  validation {
    condition     = can(regex("^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256) ", var.ssh_public_key))
    error_message = "ssh_public_key debe ser una clave pública OpenSSH."
  }
}

variable "cloud_init_ruta" {
  description = "Ruta a la plantilla cloud-init (endurecimiento de SSH y servicio de prueba)."
  type        = string
}

variable "puerto_app" {
  description = "Puerto del servicio HTTP de los nodos."
  type        = number
  default     = 8080
}

variable "health_check" {
  description = "Parámetros del health check del balanceador. Tiempo de retiro ≈ interval × unhealthy_threshold."
  type = object({
    path                = string
    interval            = number
    unhealthy_threshold = number
    healthy_threshold   = optional(number, 2)
    timeout             = optional(number, 3)
  })
  default = { path = "/healthz", interval = 10, unhealthy_threshold = 2 }

  validation {
    condition     = var.health_check.interval * var.health_check.unhealthy_threshold < 30
    error_message = "interval × unhealthy_threshold debe ser menor que 30 s para retirar un nodo caído a tiempo."
  }

  validation {
    condition     = var.health_check.timeout < var.health_check.interval
    error_message = "El timeout del health check debe ser menor que el intervalo."
  }
}

variable "retiro_conexiones" {
  description = "Segundos que el balanceador espera a que terminen las solicitudes en curso al retirar un nodo."
  type        = number
  default     = 5
}

variable "bastion_nat" {
  description = "Permite que el bastión reenvíe tráfico (instancia NAT temporal para instalar paquetes en subredes privadas)."
  type        = bool
  default     = false
}

variable "etiquetas" {
  description = "Etiquetas adicionales para todos los recursos del módulo."
  type        = map(string)
  default     = {}
}
