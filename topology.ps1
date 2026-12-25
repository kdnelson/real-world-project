$ErrorActionPreference = "Stop"

$zones   = @("us-west-2a", "us-west-2b", "us-west-2c")
$nodesJson = kubectl get nodes -o json | ConvertFrom-Json
$nodeZoneMap = @{}
$nodeList = @()

foreach ($node in $nodesJson.items) {
    $name = $node.metadata.name
    $zone = $node.metadata.labels."topology.kubernetes.io/zone"
    if (-not $zone) {
        $zone = $node.metadata.labels."failure-domain.beta.kubernetes.io/zone"
    }
    $nodeZoneMap[$name] = $zone
    $nodeList += [PSCustomObject]@{
        Node = $name
        Zone = $zone
    }
}

Write-Host "NODES AND THEIR ZONES:" -ForegroundColor Cyan
Write-Host $divider
Write-Host ("{0,-42} {1}" -f "NODE", "ZONE")
Write-Host $divider
foreach ($n in ($nodeList | Sort-Object Zone, Node)) {
    Write-Host ("{0,-42} {1}" -f $n.Node, $n.Zone)
}
Write-Host ""

$podsJson = kubectl get pods -n default -o json | ConvertFrom-Json
$podList = @()

foreach ($pod in $podsJson.items) {
    $podName  = $pod.metadata.name
    $nodeName = $pod.spec.nodeName
    $zoneName = if ($nodeName -and $nodeZoneMap.ContainsKey($nodeName)) { $nodeZoneMap[$nodeName] } else { "Unscheduled" }
    $rawApp = $pod.metadata.labels."app.kubernetes.io/name"
    
    if (-not $rawApp) { $rawApp = $pod.metadata.labels."app" }
    if (-not $rawApp) { $rawApp = ($podName -split "-")[0] }
    
    $appName = if ($rawApp -eq "cart-carts") { "carts" } else { $rawApp }
    $podList += [PSCustomObject]@{
        App  = $appName
        Pod  = $podName
        Node = $nodeName
        Zone = $zoneName
    }
}

Write-Host "PODS DISTRIBUTION BY APPLICATION:" -ForegroundColor Cyan
Write-Host $divider
Write-Host ("{0,-14} {1,-42} {2,-42} {3}" -f "APP", "POD", "NODE", "ZONE")
Write-Host $divider

foreach ($p in ($podList | Sort-Object App, Pod)) {
    Write-Host ("{0,-14} {1,-42} {2,-42} {3}" -f $p.App, $p.Pod, $p.Node, $p.Zone)
}

Write-Host ""
Write-Host "ZONE DISTRIBUTION SUMMARY:" -ForegroundColor Cyan

$apps = @($podList | Select-Object -ExpandProperty App -Unique | Sort-Object)

foreach ($app in $apps) {
    Write-Host ""
    Write-Host ">> ${app}:" -ForegroundColor White
    $appPods = @($podList | Where-Object { $_.App -eq $app })

    foreach ($zone in $zones) {
        $count = @($appPods | Where-Object { $_.Zone -eq $zone }).Count
        if ($count -eq 0) {
            Write-Host ("  {0,-14} {1,2} pods [WARNING] (no pods in this zone)" -f "${zone}:", $count) -ForegroundColor Yellow
        } else {
            Write-Host ("  {0,-14} {1,2} pods" -f "${zone}:", $count) -ForegroundColor Green
        }
    }
}
