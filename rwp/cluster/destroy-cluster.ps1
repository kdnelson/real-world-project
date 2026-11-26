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

foreach ($tool in @("aws", "terraform")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "Required CLI tool '$tool' was not found in PATH."
    }
}

$accountId = "$(aws sts get-caller-identity --query Account --output text)".Trim()
if ($LASTEXITCODE -ne 0 -or -not $accountId) {
    throw "Failed to retrieve AWS Account ID. Verify your AWS credentials."
}
$stateBucket = "tfstate-dev-$Region-$accountId"

$baseDir = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
$eksDir  = Join-Path $baseDir "eks"
$vpcDir  = Join-Path $baseDir "vpc"

Write-Host "Destroying EKS Cluster (state bucket: $stateBucket)..."
Push-Location $eksDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket") "Terraform init failed in eks"
    Invoke-Native "terraform" @("destroy", "-input=false", "-auto-approve", "-var=eks_to_vpc_state_bucket=$stateBucket") "Terraform destroy failed in eks"
}
finally {
    Pop-Location
}

Write-Host "`nDestroying VPC (state bucket: $stateBucket)..."
Push-Location $vpcDir
try {
    Invoke-Native "terraform" @("init", "-input=false", "-reconfigure", "-backend-config=bucket=$stateBucket") "Terraform init failed in vpc"
    Invoke-Native "terraform" @("destroy", "-input=false", "-auto-approve") "Terraform destroy failed in vpc"
}
finally {
    Pop-Location
}

$stopwatch.Stop()
Write-Host "`nEKS Cluster and VPC destroyed successfully in $($stopwatch.Elapsed.ToString('mm\:ss'))!"