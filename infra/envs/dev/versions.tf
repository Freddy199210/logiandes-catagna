terraform {
  required_version = ">= 1.8"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Proyecto    = "logiandes"
      Entorno     = "dev"
      Gestionado  = "opentofu"
      Repositorio = "github.com/Freddy199210/logiandes-catagna"
    }
  }
}
