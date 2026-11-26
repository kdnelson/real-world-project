variable "data_to_vpc_state_bucket" {
  type        = string
  description = "Name of the remote S3 bucket where the Terraform state is stored"
}

data "terraform_remote_state" "vpc" {
  backend = "s3"

  config = {
    bucket = var.data_to_vpc_state_bucket
    key    = "vpc/${var.environment_name}/terraform.tfstate"
    region = var.aws_region
  }
}

output "vpc_id" {
  value = data.terraform_remote_state.vpc.outputs.vpc_id
}

output "private_subnet_ids" {
  value = data.terraform_remote_state.vpc.outputs.private_subnet_ids
}

output "public_subnet_ids" {
  value = data.terraform_remote_state.vpc.outputs.public_subnet_ids
}