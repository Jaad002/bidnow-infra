# Calcula el plan con un AWS simulado: no necesita cuenta ni crea nada.
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["eu-west-1a", "eu-west-1b"] }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
}

variables {
  admin_cidr     = "203.0.113.10/32"
  ssh_public_key = "ssh-ed25519 AAAATEST"
}

run "plan_seguro" {
  command = plan

  assert {
    condition     = aws_db_instance.mysql.publicly_accessible == false
    error_message = "La base de datos no puede ser publica"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.ssh.cidr_ipv4 == var.admin_cidr
    error_message = "SSH solo debe abrirse a la IP del administrador"
  }
  assert {
    condition     = length(aws_cloudfront_distribution.main) == 2
    error_message = "Debe haber un dominio para staging y otro para produccion"
  }
}

run "rechaza_ssh_abierto" {
  command = plan
  variables {
    admin_cidr = "0.0.0.0/0"
  }
  expect_failures = [var.admin_cidr]
}

run "rechaza_repositorio_sin_numeros" {
  command = plan
  variables {
    frontend_repo = "Jaad002/bidnow-front"
  }
  expect_failures = [var.frontend_repo]
}
