# E2E: commerce/ads framework endpoints (Phase 9 e-commerce & ads reservation).
# Usage: pwsh -ExecutionPolicy Bypass -File server/e2e-commerce.ps1 [-Base http://127.0.0.1:18080]
param(
    [string]$Base = 'http://127.0.0.1:18080'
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

# 2) product catalog (public, seeded)
$products = Invoke-RestMethod -Uri "$Base/api/v1/products" -TimeoutSec 10
Check 'products code=0'        ($products.code -eq 0)
Check 'products non-empty'     (@($products.data).Count -ge 3)
$p0 = @($products.data)[0]
Check 'product has id/title/priceCents/currency' `
    ($null -ne $p0.id -and $p0.title -and ($null -ne $p0.priceCents) -and $p0.currency)

# 3) category filter
$merch = Invoke-RestMethod -Uri "$Base/api/v1/products?category=merch" -TimeoutSec 10
Check 'category filter code=0' ($merch.code -eq 0)
Check 'category=merch all match' (@($merch.data | Where-Object { $_.category -ne 'merch' }).Count -eq 0)

# 4) product detail by id
$detail = Invoke-RestMethod -Uri "$Base/api/v1/products/1" -TimeoutSec 10
Check 'detail code=0'   ($detail.code -eq 0)
Check 'detail id=1'     ("$($detail.data.id)" -eq '1')

# 5) product not found -> 404
$got404 = $false
try {
    Invoke-RestMethod -Uri "$Base/api/v1/products/999999" -TimeoutSec 10 | Out-Null
} catch {
    $got404 = ($_.Exception.Response.StatusCode.value__ -eq 404)
}
Check 'missing product -> 404' $got404

# 6) ads for feed placement
$ads = Invoke-RestMethod -Uri "$Base/api/v1/ads?placement=feed" -TimeoutSec 10
Check 'ads code=0'        ($ads.code -eq 0)
Check 'ads non-empty'     (@($ads.data).Count -ge 1)
Check 'ads all placement=feed' (@($ads.data | Where-Object { $_.placement -ne 'feed' }).Count -eq 0)

# 7) ads for unknown placement -> empty list
$none = Invoke-RestMethod -Uri "$Base/api/v1/ads?placement=nonexistent" -TimeoutSec 10
Check 'unknown placement code=0' ($none.code -eq 0)
Check 'unknown placement empty'  (@($none.data).Count -eq 0)

Write-Host "`n== e2e-commerce: $script:pass passed, $script:fail failed =="
if ($script:fail -gt 0) { exit 1 } else { exit 0 }