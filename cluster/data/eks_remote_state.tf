
variable "data_to_eks_state_bucket" {
  type        = string
  description = "Name of the remote S3 bucket where the Terraform state is stored"
}

data "terraform_remote_state" "eks" {
  backend = "s3"

  config = {
    bucket = var.data_to_eks_state_bucket
    key    = "eks/dev/terraform.tfstate"
    region = var.aws_region
  }
}

output "eks_cluster_name" {
  value = data.terraform_remote_state.eks.outputs.eks_cluster_name
}

output "eks_cluster_id" {
  value = data.terraform_remote_state.eks.outputs.eks_cluster_id
}