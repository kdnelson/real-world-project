$ErrorActionPreference = "Stop"

$services = @("catalog", "cart", "checkout", "orders", "ui")
$chartBase = "oci://public.ecr.aws/aws-containers/retail-store-sample"
$version = "1.3.0"
$appsDir = Join-Path $PSScriptRoot "apps"

Write-Host "Starting Helm installs for Retail Store Sample App..."

foreach ($svc in $services) {
    Write-Host "`nInstalling $svc Service..."
    $valuesFile = Join-Path $appsDir "values-$svc.yaml"
    
    helm upgrade --install $svc "$chartBase-$svc-chart" `
        --version $version `
        -f "$valuesFile" `
        --wait --timeout 3m

    if ($LASTEXITCODE -ne 0) {
        throw "Helm install failed for $svc (Exit Code: $LASTEXITCODE)"
    }
}

Write-Host "All Helm installs completed successfully!"