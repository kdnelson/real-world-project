$ErrorActionPreference = "Stop"

$services = @("ui", "orders", "checkout", "cart", "catalog")

Write-Host "Starting Helm uninstalls for Retail Store Sample App..."

foreach ($svc in $services) {
    Write-Host "`nUninstalling $svc Service..."
    
    helm uninstall $svc --wait

    if ($LASTEXITCODE -ne 0) {
        Write-Warning "Failed to uninstall $svc (it may already be removed)."
    }
}

Write-Host "All Helm uninstalls completed!"