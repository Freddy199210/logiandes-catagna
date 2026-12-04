variable "entorno" {
  description = "Nombre del entorno (p. ej. dev); forma parte del nombre de la CA y de la ruta en Parameter Store."
  type        = string
}

variable "vigencia_horas" {
  description = "Vigencia del certificado de la CA, en horas."
  type        = number
  default     = 8760
}

variable "etiquetas" {
  description = "Etiquetas adicionales."
  type        = map(string)
  default     = {}
}
