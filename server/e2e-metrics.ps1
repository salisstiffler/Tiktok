# E2E: admin operational metrics endpoint (Phase 9 monitoring).
# Usage: pwsh -ExecutionPolicy Bypass -File server/e2e-metrics.ps1 [-Base http://127.0.0.1:18080] [-Key ripple-admin-dev-key]
param(
    [string]$Base = 'http://127.0.0.1:18080',
    [string]$Key  = 'ripple-admin-dev-key'
)

$ErrorActionPreference = 'Stop'
$script:pass = 0
$script:fail = 0
function Check($name, $cond) {
    if ($cond) { $script:pass++; Write-Host "PASS: $name" }
    else       { $script:fail++; Write-Host "FAIL: $name" }
}

# 1) health endpoint
$health = Invoke-RestMethod -Uri "$Base/health" -TimeoutSec 10
Check 'health code=0' ($health.code -eq 0)

# 2) metrics WITHOUT admin key -> 403
$got403 = $false
try {
    Invoke-RestMethod -Uri "$Base/api/v1/admin/metrics" -TimeoutSec 10 | Out-Null
} catch {
    $got403 = ($_.Exception.Response.StatusCode.value__ -eq 403)
}
Check 'metrics without key -> 403' $got403

# 3) metrics WITH admin key -> 200, code=0, expected shape
$m = Invoke-RestMethod -Uri "$Base/api/v1/admin/metrics" -Headers @{'X-Admin-Key'=$Key} -TimeoutSec 15
Check 'metrics code=0'            ($m.code -eq 0)
Check 'users.total > 0'           ($m.data.users.total -gt 0)
Check 'videos.total >= 0'         ($m.data.videos.total -ge 0)
Check 'live group present'        ($null -ne $m.data.live.livingNow)
Check 'dependencies.database true' ($m.data.dependencies.database -eq $true)
Check 'uptimeSeconds present'     ($null -ne $m.data.uptimeSeconds)

Write-Host "`n== e2e-metrics: $script:pass passed, $script:fail failed =="
if ($script:fail -gt 0) { exit 1 } else { exit 0 }