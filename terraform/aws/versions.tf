terraform {
  required_version = ">= 1.11"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.75" }
    random = { source = "hashicorp/random", version = "~> 3.7" }
  }

  # El bucket se indica al iniciar:
  #   terraform init -backend-config="bucket=<salida state_bucket de bootstrap>"
  backend "s3" {
    key          = "bidnow/aws.tfstate"
    region       = "eu-west-1"
    encrypt      = true
    use_lockfile = true # evita que dos ejecuciones a la vez se pisen
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "bidnow", ManagedBy = "terraform" }
  }
}

data "aws_caller_identity" "current" {}

locals {
  environments = toset(["staging", "production"])
  account_id   = data.aws_caller_identity.current.account_id
}
