# Se ejecuta UNA vez, antes que el resto: crea el bucket donde Terraform guarda su
# estado y la alerta de gasto. Su propio estado se queda en local.
terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.75" }
  }
}

variable "region" {
  type    = string
  default = "eu-west-1"
}

variable "alert_email" {
  description = "Correo que recibe las alertas de gasto"
  type        = string
}

variable "monthly_budget_usd" {
  type    = number
  default = 30
}

provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "state" {
  bucket = "bidnow-tfstate-${data.aws_caller_identity.current.account_id}"

  lifecycle {
    prevent_destroy = true
  }
}

# Con versiones se puede recuperar un estado anterior si algo lo estropea.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_budgets_budget" "monthly" {
  name         = "bidnow-mensual"
  budget_type  = "COST"
  limit_amount = var.monthly_budget_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Por defecto AWS descuenta los creditos y el gasto pareceria cero.
  cost_types {
    include_credit = false
  }

  dynamic "notification" {
    for_each = [50, 90]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [var.alert_email]
    }
  }
}

output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}
