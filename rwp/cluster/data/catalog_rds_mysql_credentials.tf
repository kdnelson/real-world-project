# Generate a random, RDS-compatible password (excludes '/', '@', '"', and spaces)
resource "random_password" "retailstore_db_password" {
  length           = 16
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

# Create the AWS Secrets Manager Secret in var.aws_region (us-west-2)
resource "aws_secretsmanager_secret" "retailstore_secret" {
  name                    = "retailstore-db-secret-1"
  description             = "RetailStore RDS MySQL Credentials (${var.environment_name})"
  recovery_window_in_days = 0
  tags                    = var.tags
}

# Store the username and generated password as JSON in the secret
resource "aws_secretsmanager_secret_version" "retailstore_secret_value" {
  secret_id = aws_secretsmanager_secret.retailstore_secret.id
  secret_string = jsonencode({
    username = "cataloguser"
    password = random_password.retailstore_db_password.result
  })
}

locals {
  retailstore_secret_json = jsondecode(aws_secretsmanager_secret_version.retailstore_secret_value.secret_string)
}


# --------------------------------------------------------------------
# ⚠️ TEMPORARY DEBUG OUTPUTS (NOT RECOMMENDED FOR PRODUCTION)
# --------------------------------------------------------------------
# These outputs are only for verifying that Terraform correctly fetched
# username and password from AWS Secrets Manager. 
# REMOVE or comment out after validation to avoid exposing credentials.
# --------------------------------------------------------------------

output "debug_retailstore_secret_username" {
  description = "⚠️ For testing only: DB username from Secrets Manager"
  value       = local.retailstore_secret_json.username
  sensitive   = true
}

output "debug_retailstore_secret_password" {
  description = "⚠️ For testing only: DB password from Secrets Manager"
  value       = local.retailstore_secret_json.password
  sensitive   = true
}

# If you want to actually see the values just once (for validation), you can run:
# terraform output -json | jq -r '.debug_retailstore_secret_username.value'
# terraform output -json | jq -r '.debug_retailstore_secret_password.value'