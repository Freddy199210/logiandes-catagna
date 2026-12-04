variable "nombre" {
  description = "Prefijo para nombrar y etiquetar los recursos (p. ej. logiandes-dev)."
  type        = string
}

variable "vpc_id" {
  description = "VPC donde se crean los grupos de seguridad del almacenamiento."
  type        = string
}

variable "zonas_datos" {
  description = "Zonas de las subredes de datos, en el mismo orden que subredes_datos."
  type        = list(string)
}

variable "subredes_datos" {
  description = "Subredes de datos (una por zona): MinIO y el nodo de claves viven en ellas, sin salida a Internet."
  type        = list(string)

  validation {
    condition     = length(var.subredes_datos) >= 3
    error_message = "Se esperan tres subredes de datos (us-east-2a, 2b y 2c)."
  }
}

variable "cidrs_datos" {
  description = "CIDR de las subredes de datos, en el mismo orden (para las IP fijas)."
  type        = list(string)
}

variable "grupos_seguridad" {
  description = "Grupos de seguridad existentes que deben poder hablar con el almacenamiento: app, datos (pgBackRest), restauracion y bastion (SSH)."
  type = object({
    app          = string
    datos        = string
    restauracion = string
    bastion      = string
  })
}

variable "tipo_instancia" {
  description = "Tipo de instancia EC2 (capa gratuita)."
  type        = string
  default     = "t3.micro"
}

variable "nodos_minio" {
  description = "Nodos MinIO (cada uno con unidades_nodo unidades). Total de unidades >= 4 para EC:2."
  type        = number
  default     = 4

  validation {
    condition     = var.nodos_minio >= 2 && var.nodos_minio <= 6
    error_message = "nodos_minio debe estar entre 2 y 6."
  }
}

variable "unidades_nodo" {
  description = "Unidades (volúmenes EBS) por nodo MinIO."
  type        = number
  default     = 1

  validation {
    condition     = var.unidades_nodo >= 1 && var.unidades_nodo <= 4
    error_message = "unidades_nodo debe estar entre 1 y 4."
  }
}

variable "tam_unidad_gb" {
  description = "Tamaño en GiB de la unidad de datos (volumen EBS cifrado) de cada nodo MinIO."
  type        = number
  default     = 10

  validation {
    condition     = var.tam_unidad_gb >= 5
    error_message = "Cada unidad de MinIO debe tener al menos 5 GiB."
  }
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
  description = "Plantilla cloud-init de los nodos de almacenamiento y de claves."
  type        = string
}

variable "dir_config" {
  description = "Carpeta storage/ del repositorio (configuración de MinIO, KES, Vault, systemd y scripts de nodo)."
  type        = string
}

variable "ca_cert_pem" {
  description = "Certificado de la CA del laboratorio (módulo pki)."
  type        = string
}

variable "ca_key_pem" {
  description = "Clave privada de la CA del laboratorio (módulo pki)."
  type        = string
  sensitive   = true
}

variable "ca_parametro" {
  description = "Ruta del certificado de la CA en Parameter Store (módulo pki)."
  type        = string
}

variable "versiones" {
  description = "Versiones de los binarios que se descargan (con verificación de su suma SHA-256)."
  type = object({
    minio = string
    mc    = string
    kes   = string
    vault = string
  })
}

variable "etiquetas" {
  description = "Etiquetas adicionales."
  type        = map(string)
  default     = {}
}
