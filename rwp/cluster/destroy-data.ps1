param (
    [string]$EnvironmentName = "dev",
    [string]$AwsRegion = "us-west-2",
    [string]$StateBucket = $env:TF_STATE_BUCKET
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($StateBucket)) {
    $AccountId = (aws sts get-caller-identity --query Account --output text).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($AccountId)) {
        throw "Failed to retrieve AWS Account ID. Verify your AWS CLI credentials."
    }
    $StateBucket = "tfstate-$EnvironmentName-$AwsRegion-$AccountId"
}

$StateKey = "data/$EnvironmentName/terraform.tfstate"

Write-Host "Delete RetailStore AWS Data ($EnvironmentName) using bucket: $StateBucket"

Push-Location -Path "data"

try {
    $initArgs = @(
        "init"
        "-input=false"
        "-reconfigure"
        "-backend-config=bucket=$StateBucket"
        "-backend-config=key=$StateKey"
        "-backend-config=region=$AwsRegion"
    )
    & terraform @initArgs
    if ($LASTEXITCODE -ne 0) { throw "Terraform init failed with exit code $LASTEXITCODE" }

    $destroyArgs = @(
        "destroy"
        "-input=false"
        "-auto-approve"
        "-var=environment_name=$EnvironmentName"
        "-var=data_to_eks_state_bucket=$StateBucket"
        "-var=data_to_vpc_state_bucket=$StateBucket"
        "-var=aws_region=$AwsRegion"
    )
    & terraform @destroyArgs
    if ($LASTEXITCODE -ne 0) { throw "Terraform destroy failed with exit code $LASTEXITCODE" }

    Write-Host ""
    Write-Host "Cleaning up local Terraform cache..."

    if (Test-Path -Path ".terraform") {
        Remove-Item -Path ".terraform" -Recurse -Force
    }
    if (Test-Path -Path ".terraform.lock.hcl") {
        Remove-Item -Path ".terraform.lock.hcl" -Force
    }

    Write-Host ""
    Write-Host "RetailStore AWS Data (RDS MySQL, RDS PostgreSQL, ElastiCache, SQS) destroyed successfully!"
}
finally {
    Pop-Location
}