variable "region" {
  type    = string
  default = "eu-west-1"
}

variable "admin_cidr" {
  description = "Tu IP publica con /32: la unica que puede entrar por SSH"
  type        = string

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && !endswith(var.admin_cidr, "/0")
    error_message = "Usa tu IP con /32, por ejemplo 203.0.113.10/32. No abras SSH a todo internet."
  }
}

variable "ssh_public_key" {
  description = "Contenido de tu clave publica SSH (el archivo .pub)"
  type        = string
}

variable "instance_type" {
  description = "8 GB de memoria: k3s, Argo CD, monitorizacion y dos entornos"
  type        = string
  default     = "m7i-flex.large"
}

variable "db_backup_days" {
  description = "Dias de copias de RDS. Las cuentas gratuitas pueden limitarlo a 1"
  type        = number
  default     = 1
}

variable "frontend_repo" {
  description = "Repositorio del front que puede desplegar en S3: cuenta@numero/repositorio@numero"
  type        = string
  # GitHub se identifica asi ante AWS. Los numeros no cambian: si alguien se quedara con el
  # nombre de la cuenta, no heredaria el permiso. Salen de https://api.github.com/repos/CUENTA/REPO
  default = "Jaad002@373807417/bidnow-front@1512315699"

  validation {
    condition     = can(regex("^[^@/]+@[0-9]+/[^@/]+@[0-9]+$", var.frontend_repo))
    error_message = "Usa el formato cuenta@numero/repositorio@numero."
  }
}

variable "secret_version" {
  description = "Subelo en 1 para generar contrasenas nuevas (despues, vuelve a pasar Ansible)"
  type        = number
  default     = 1
}
