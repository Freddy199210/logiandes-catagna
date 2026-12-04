variable "region" {
  description = "Región de AWS. La cuenta del curso solo permite us-east-2 (ver actualización del ADR-0003)."
  type        = string
  default     = "us-east-2"
}

variable "bucket_estado" {
  description = "Bucket S3 del estado remoto, creado por infra/bootstrap (salida bucket_estado)."
  type        = string
}

variable "state_passphrase" {
  description = "Frase para cifrar el estado (≥ 16 caracteres). Se entrega con TF_VAR_state_passphrase; nunca se versiona."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.state_passphrase) >= 16
    error_message = "La frase de cifrado del estado debe tener al menos 16 caracteres."
  }
}

variable "admin_cidr" {
  description = "IP pública del administrador en formato /32 (único origen SSH hacia el bastión)."
  type        = string
}

variable "ssh_public_key_path" {
  description = "Ruta a la clave pública SSH (.pub) del administrador."
  type        = string
  default     = "~/.ssh/logiandes_ed25519.pub"
}

variable "nodos_por_zona" {
  description = "Nodos de aplicación por zona (≥ 2 en total con dos zonas)."
  type        = number
  default     = 1
}

variable "tipo_instancia" {
  description = "Tipo de instancia EC2 (capa gratuita)."
  type        = string
  default     = "t3.micro"
}

variable "salida_temporal" {
  description = "Tarea 3: salida a Internet temporal por el bastión (instancia NAT gratuita) para instalar paquetes. Debe volver a false al terminar."
  type        = bool
  default     = false
}

variable "crear_restauracion" {
  description = "Crear el nodo aislado de restauración PITR."
  type        = bool
  default     = true
}

variable "miembros_pg" {
  description = "Miembros del clúster PostgreSQL (3 en la Tarea 3; 1 en la Tarea 4 por la cuota de 16 vCPU de la cuenta)."
  type        = number
  default     = 3
}

variable "habilitar_nat" {
  description = "Crear la puerta NAT para las subredes de aplicación (tiene costo por hora; desactivada en dev)."
  type        = bool
  default     = false
}
