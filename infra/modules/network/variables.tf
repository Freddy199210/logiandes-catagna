variable "nombre" {
  description = "Prefijo para nombrar y etiquetar los recursos (p. ej. logiandes-dev)."
  type        = string
}

variable "cidr" {
  description = "Bloque CIDR de la VPC. Se divide en subredes /24: públicas (0-9), aplicación (10-19) y datos (20-29)."
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = can(cidrnetmask(var.cidr)) && tonumber(split("/", var.cidr)[1]) <= 20
    error_message = "cidr debe ser un bloque válido de tamaño /20 o mayor (p. ej. 10.0.0.0/16)."
  }
}

variable "zonas" {
  description = "Zonas de disponibilidad a usar (una subred de cada tipo por zona). Mínimo dos para alta disponibilidad."
  type        = list(string)

  validation {
    condition     = length(var.zonas) >= 2
    error_message = "Se requieren al menos dos zonas para eliminar el punto único de falla."
  }
}

variable "admin_cidr" {
  description = "IP pública del administrador en formato /32; es el único origen permitido hacia el bastión por SSH."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && endswith(var.admin_cidr, "/32")
    error_message = "admin_cidr debe ser una sola dirección IPv4 en formato /32."
  }
}

variable "puerto_app" {
  description = "Puerto TCP en el que escuchan los nodos de aplicación (tráfico y health checks)."
  type        = number
  default     = 8080
}

variable "puerto_datos" {
  description = "Puerto TCP reservado para la base de datos de la subred de datos (PostgreSQL en la Tarea 3)."
  type        = number
  default     = 5432
}

variable "habilitar_nat" {
  description = "Si es true, crea una puerta NAT (única, por costo; ADR-0003) para dar salida a Internet a las subredes de aplicación."
  type        = bool
  default     = false
}

variable "zonas_datos" {
  description = "Zonas para las subredes de datos (Tarea 3: tres zonas para el quórum de etcd). Si es null, se usan las mismas zonas que la aplicación."
  type        = list(string)
  default     = null

  validation {
    condition     = var.zonas_datos == null || length(coalesce(var.zonas_datos, ["x", "y"])) >= 2
    error_message = "zonas_datos debe tener al menos dos zonas."
  }
}

variable "endpoint_s3" {
  description = "Crear el endpoint de puerta de enlace de S3 (sin costo) asociado a la subred de datos, para los respaldos."
  type        = bool
  default     = true
}

variable "etiquetas" {
  description = "Etiquetas adicionales para todos los recursos del módulo."
  type        = map(string)
  default     = {}
}
