terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.95" # EKS 모듈 v20.37.2 요구: >= 5.95, < 6.0
    }
  }
}

provider "aws" {
  region  = var.region
  profile = var.aws_profile != "" ? var.aws_profile : null

  default_tags {
    tags = {
      Project   = var.project
      Customer  = var.customer
      ManagedBy = "terraform"
      Repo      = "refactory-lgcns6th/venfit-infra-customer"
    }
  }
}

locals {
  name = "${var.project}-${var.customer}"
}
