variable "nombre" {
  description = "Prefijo para nombrar y etiquetar los recursos (p. ej. logiandes-dev)."
  type        = string
}

variable "vpc_id" {
  description = "VPC donde se crea el grupo de seguridad del nodo de restauración."
  type        = string
}

variable "zonas_datos" {
  description = "Zonas de las subredes de datos, en el mismo orden que subredes_datos."
  type        = list(string)
}

variable "subredes_datos" {
  description = "IDs de las subredes de datos (una por zona). Un miembro del clúster por subred."
  type        = list(string)

  validation {
    condition     = length(var.subredes_datos) >= 3
    error_message = "El clúster Patroni + etcd necesita tres subredes de datos (quórum de 3 miembros)."
  }
}

variable "cidrs_datos" {
  description = "CIDR de las subredes de datos, en el mismo orden que subredes_datos (para IPs fijas y pg_hba)."
  type        = list(string)
}

variable "cidrs_app" {
  description = "CIDR de las subredes de aplicación: únicos orígenes aceptados por pg_hba para la base de la aplicación."
  type        = list(string)
}

variable "grupo_seguridad_datos" {
  description = "Grupo de seguridad de la subred de datos (creado por el módulo network)."
  type        = string
}

variable "grupo_seguridad_bastion" {
  description = "Grupo de seguridad del bastión (origen SSH permitido hacia el nodo de restauración)."
  type        = string
}

variable "prefijo_s3" {
  description = "Lista de prefijos de S3 del endpoint de puerta de enlace (salida 443 del nodo de restauración)."
  type        = string
}

variable "tipo_instancia" {
  description = "Tipo de instancia EC2 de los nodos de datos (capa gratuita)."
  type        = string
  default     = "t3.micro"
}

variable "ssh_public_key" {
  description = "Clave pública OpenSSH autorizada para el usuario deploy."
  type        = string

  validation {
    condition     = can(regex("^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256) ", var.ssh_public_key))
    error_message = "ssh_public_key debe ser una clave pública OpenSSH."
  }
}

variable "cloud_init_ruta" {
  description = "Plantilla cloud-init de los nodos de datos."
  type        = string
}

variable "dir_config" {
  description = "Carpeta data/ del repositorio con las plantillas de Patroni, etcd, pgBackRest, systemd y los scripts de nodo."
  type        = string
}

variable "version_pg" {
  description = "Versión mayor de PostgreSQL (16 o superior)."
  type        = number
  default     = 17

  validation {
    condition     = var.version_pg >= 16
    error_message = "La Tarea 3 exige PostgreSQL 16 o superior."
  }
}

variable "retencion" {
  description = "Retención de pgBackRest: respaldos completos y diferenciales que se conservan."
  type = object({
    completos     = number
    diferenciales = number
  })
  default = { completos = 2, diferenciales = 7 }
}

variable "crear_restauracion" {
  description = "Crear el nodo aislado para la prueba de restauración PITR."
  type        = bool
  default     = true
}

variable "etiquetas" {
  description = "Etiquetas adicionales para todos los recursos del módulo."
  type        = map(string)
  default     = {}
}
