[CmdletBinding()]
param(
    [string]$Region = "us-west-2"
)

$ErrorActionPreference = "Stop"
$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

function Invoke-Native {
    param(
        [Parameter(Mandatory)] [string]$Command,
        [Parameter(Mandatory)] [string[]]$Arguments,
        [string]$ErrorMessage = "Command '$Command' failed"
    )
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$ErrorMessage (Exit Code: $LASTEXITCODE)"
    }
}

foreach ($tool in @("aws", "terraform", "kubectl", "helm")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "Required CLI tool '$tool' was not found in PATH."
    }
}

$accountId = "$(aws sts get-caller-identity --query Account --output text)".Trim()
if ($LASTEXITCODE -ne 0 -or -not $accountId) {
    throw "Failed to retrieve AWS Account ID. Verify your AWS credentials."
}
$stateBucket = "tfstate-dev-$Region-$accountId"

Write-Host "Checking Terraform state bucket ($stateBucket) in $Region..."
$existingBucket = "$(aws s3api list-buckets --query "Buckets[?Name=='$stateBucket'].Name" --output text)".Trim()

if (-not $existingBucket) {
    Write-Host "Creating S3 state bucket: $stateBucket..."
    Invoke-Native "aws" @(
        "s3api", "create-bucket",
        "--bucket", $stateBucket,
        "--region", $Region,
        "--create-bucket-configuration", "LocationConstraint=$Region"
    ) "Failed to create S3 bucket $stateBucket"

    Invoke-Native "aws" @(
        "s3api", "put-bucket-versioning",
        "--bucket", $stateBucket,
        "--versioning-configuration", "Status=Enabled",
        "--region", $Region
    ) "Failed to enable versioning on $stateBucket"

    Invoke-Native "aws" @(
        "s3api", "put-public-access-block",
        "--bucket", $stateBucket,
        "--public-access-block-configuration", "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true",
        "--region", $Region
    ) "Failed to block public access on $stateBucket"
}
else {
    Write-Host "State bucket $stateBucket already exists."
}

Write-Host "`nUpdating Helm chart repositories..."
$eksRepo = "https://" + "aws.github.io/" + "eks-charts"
$csiRepo = "https://" + "kubernetes-sigs.github.io/" + "secrets-store-csi-driver/charts"

Invoke-Native "helm" @("repo", "add", "eks", $eksRepo, "--force-update") "Failed to add eks Helm repo"
Invoke-Native "helm" @("repo", "add", "secrets-store-csi-driver", $csiRepo, "--force-update") "Failed to add secrets-store-csi-driver Helm repo"
Invoke-Native "helm" @("repo", "update") "Failed to update Helm repositories"

$baseDir = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
$vpcDir  = Join-Path $baseDir "vpc"
$eksDir  = Join-Path $baseDir "eks"

Write-Host "`nCreating VPC using Terraform..."
Push-Location $vpcDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket") "Terraform init failed in vpc"
    Invoke-Native "terraform" @("apply", "-input=false", "-auto-approve") "Terraform apply failed in vpc"
}
finally {
    Pop-Location
}

Write-Host "`nCreating EKS Cluster using Terraform..."
Push-Location $eksDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket") "Terraform init failed in eks"
    Invoke-Native "terraform" @("apply", "-input=false", "-auto-approve", "-var=eks_to_vpc_state_bucket=$stateBucket") "Terraform apply failed in eks"
}
finally {
    Pop-Location
}

Write-Host "`nUpdating kubeconfig in $Region..."
$clusters = "$(aws eks list-clusters --region $Region --query "clusters" --output text)".Trim()
if ($LASTEXITCODE -eq 0 -and $clusters) {
    $clusterName = ($clusters -split "\s+")[0]
    Invoke-Native "aws" @("eks", "update-kubeconfig", "--region", $Region, "--name", $clusterName) "Failed to update kubeconfig for $clusterName"
    Invoke-Native "kubectl" @("get", "nodes") "kubectl failed to connect to $clusterName"
}
else {
    throw "No EKS cluster found in $Region to update kubeconfig."
}

$stopwatch.Stop()
Write-Host "`nEKS Cluster and VPC creation completed successfully in $($stopwatch.Elapsed.ToString('mm\:ss'))!"