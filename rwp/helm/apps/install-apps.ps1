$ErrorActionPreference = "Stop"

$services = @("catalog", "cart", "checkout", "orders", "ui")
$chartBase = "oci://public.ecr.aws/aws-containers/retail-store-sample"
$version = "1.3.0"

Write-Host "--------------------------------------------"
Write-Host "Starting Helm installs for Retail Store Sample App..."
Write-Host "--------------------------------------------"

foreach ($svc in $services) {
    Write-Host "`nInstalling $svc Service..."
    
    helm upgrade --install $svc "$chartBase-$svc-chart" `
        --version $version `
        -f "values-$svc.yaml" `
        --wait --timeout 3m

    if ($LASTEXITCODE -ne 0) {
        throw "Helm install failed for $svc (Exit Code: $LASTEXITCODE)"
    }
}

Write-Host "`n--------------------------------------------"
Write-Host "All Helm installs completed successfully!"
Write-Host "--------------------------------------------"