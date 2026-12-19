terraform {
  required_version = ">= 1.12.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }

    helm = {
      source  = "hashicorp/helm"
      #version = ">= 3.0"
      version = "~> 3.0"
    }

    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.28"
    }
  }

  backend "s3" {
    key            = "karpenter/dev/terraform.tfstate"            
    region         = "us-west-2"                            
    encrypt        = true                                   
    use_lockfile   = true     
  }
}

provider "aws" {
  region = var.aws_region
}
