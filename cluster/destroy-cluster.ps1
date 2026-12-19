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

function Invoke-BestEffort {
    param(
        [Parameter(Mandatory)] [string]$Command,
        [Parameter(Mandatory)] [string[]]$Arguments
    )
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & $Command @Arguments 2>$null | Out-Null
    }
    finally {
        $ErrorActionPreference = $prevPref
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

Write-Host "Checking for active EKS clusters in $Region to clean up Karpenter nodes..."
$prevPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$clusters = "$(aws eks list-clusters --region $Region --query "clusters" --output text 2>$null)".Trim()
$clusterExitCode = $LASTEXITCODE
$ErrorActionPreference = $prevPref

if ($clusterExitCode -eq 0 -and $clusters) {
    $clusterName = ($clusters -split "\s+")[0]
    Write-Host "Found cluster '$clusterName'. Updating kubeconfig..."
    Invoke-BestEffort "aws" @("eks", "update-kubeconfig", "--region", $Region, "--name", $clusterName)

    Write-Host "Deleting Karpenter NodePools, NodeClaims, and EC2NodeClasses..."
    Invoke-BestEffort "kubectl" @("delete", "nodepools", "--all", "--ignore-not-found=true", "--timeout=120s")
    Invoke-BestEffort "kubectl" @("delete", "nodeclaims", "--all", "--ignore-not-found=true", "--timeout=120s")
    Invoke-BestEffort "kubectl" @("delete", "ec2nodeclasses", "--all", "--ignore-not-found=true", "--timeout=60s")
}
else {
    Write-Host "No active EKS cluster found in $Region. Skipping Kubernetes-level Karpenter cleanup."
}

Write-Host "Verifying all Karpenter-managed EC2 instances are terminated..."
$karpenterInstances = "$(aws ec2 describe-instances `
    --region $Region `
    --filters "Name=tag-key,Values=karpenter.sh/nodepool" "Name=instance-state-name,Values=pending,running,stopping,stopped" `
    --query "Reservations[].Instances[].InstanceId" `
    --output text)".Trim()

if ($karpenterInstances) {
    $instanceIds = $karpenterInstances -split "\s+"
    Write-Host "Terminating remaining Karpenter EC2 instances: $($instanceIds -join ', ')..."
    Invoke-Native "aws" (@("ec2", "terminate-instances", "--region", $Region, "--instance-ids") + $instanceIds) "Failed to terminate Karpenter EC2 instances"

    Write-Host "Waiting for Karpenter EC2 instances to finish terminating..."
    Invoke-Native "aws" (@("ec2", "wait", "instance-terminated", "--region", $Region, "--instance-ids") + $instanceIds) "Timed out waiting for EC2 instances to terminate"
}
else {
    Write-Host "No active Karpenter EC2 instances remaining."
}

$baseDir      = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
$karpenterDir = Join-Path $baseDir "karpenter"
$eksDir       = Join-Path $baseDir "eks"
$vpcDir       = Join-Path $baseDir "vpc"

Write-Host "`nDestroying Karpenter stack (state bucket: $stateBucket)..."
Push-Location $karpenterDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket", "-backend-config=region=$Region") "Terraform init failed in karpenter"
    Invoke-Native "terraform" @(
        "destroy", "-input=false", "-auto-approve",
        "-var=aws_region=$Region",
        "-var=karpenter_to_eks_state_bucket=$stateBucket",
        "-var=karpenter_to_vpc_state_bucket=$stateBucket"
    ) "Terraform destroy failed in karpenter"
}
finally {
    Pop-Location
}

Write-Host "`nDestroying EKS Cluster (state bucket: $stateBucket)..."
Push-Location $eksDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket", "-backend-config=region=$Region") "Terraform init failed in eks"
    Invoke-Native "terraform" @("destroy", "-input=false", "-auto-approve", "-var=eks_to_vpc_state_bucket=$stateBucket") "Terraform destroy failed in eks"
}
finally {
    Pop-Location
}

Write-Host "`nDestroying VPC (state bucket: $stateBucket)..."
Push-Location $vpcDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket", "-backend-config=region=$Region") "Terraform init failed in vpc"
    Invoke-Native "terraform" @("destroy", "-input=false", "-auto-approve") "Terraform destroy failed in vpc"
}
finally {
    Pop-Location
}

$stopwatch.Stop()
Write-Host "`nKarpenter, EKS Cluster, and VPC destroyed successfully in $($stopwatch.Elapsed.ToString('mm\:ss'))!"
