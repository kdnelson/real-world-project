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

function Get-TfOutput {
    param([string]$Name)
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $val = & terraform output -raw $Name 2>$null
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($val)) {
            return "$val".Trim()
        }
    }
    finally {
        $ErrorActionPreference = $prevPref
    }
    return $null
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

$baseDir       = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
$vpcDir        = Join-Path $baseDir "vpc"
$eksDir        = Join-Path $baseDir "eks"
$karpenterDir  = Join-Path $baseDir "karpenter"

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

Write-Host "`nDeploying Karpenter infrastructure & controller using Terraform..."
$prevPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"
& helm registry logout public.ecr.aws 2>$null | Out-Null
$ErrorActionPreference = $prevPref

Push-Location $karpenterDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket") "Terraform init failed in karpenter"
    Invoke-Native "terraform" @(
        "apply", "-input=false", "-auto-approve",
        "-var=aws_region=$Region",
        "-var=karpenter_to_eks_state_bucket=$stateBucket",
        "-var=karpenter_to_vpc_state_bucket=$stateBucket"
    ) "Terraform apply failed in karpenter"

    $clusterName           = Get-TfOutput "eks_cluster_name"
    $karpenterNodeRoleName = Get-TfOutput "karpenter_node_role_name"
}
finally {
    Pop-Location
}

if (-not $clusterName) {
    $clusters = "$(aws eks list-clusters --region $Region --query "clusters" --output text)".Trim()
    if ($LASTEXITCODE -eq 0 -and $clusters) {
        $clusterName = ($clusters -split "\s+")[0]
    }
    else {
        throw "No EKS cluster found in $Region."
    }
}

Write-Host "`nUpdating kubeconfig for $clusterName in $Region..."
Invoke-Native "aws" @("eks", "update-kubeconfig", "--region", $Region, "--name", $clusterName) "Failed to update kubeconfig for $clusterName"
Invoke-Native "kubectl" @("get", "nodes") "kubectl failed to connect to $clusterName"

Write-Host "`nApplying Karpenter EC2NodeClass and NodePool manifests..."
$yamlFiles = Get-ChildItem -Path $karpenterDir -Filter "*.y*ml"

if (-not $yamlFiles) {
    throw "No YAML manifest files found in $karpenterDir."
}

foreach ($file in $yamlFiles) {
    $content = Get-Content -Path $file.FullName -Raw

    if ($karpenterNodeRoleName) {
        $content = $content -replace 'role:\s*"?arn:aws:iam::\d+:role/[^"\r\n]+"?', "role: `"$karpenterNodeRoleName`""
    }
    $content = $content -replace 'retail-dev-eksdemo1', $clusterName

    $tempFile = Join-Path ([System.IO.Path]::GetTempPath()) "karpenter-rendered-$($file.Name)"
    try {
        Set-Content -Path $tempFile -Value $content -Encoding utf8
        Write-Host "Applying $($file.Name)..."
        Invoke-Native "kubectl" @("apply", "-f", $tempFile) "Failed to apply $($file.Name)"
    }
    finally {
        if (Test-Path $tempFile) {
            Remove-Item $tempFile -Force
        }
    }
}

$stopwatch.Stop()
Write-Host "`nEKS Cluster, VPC, and Karpenter setup completed successfully in $($stopwatch.Elapsed.ToString('mm\:ss'))!"
