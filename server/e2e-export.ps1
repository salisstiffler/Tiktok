# 数据导出 E2E(阶段 7e):
# 1) 注册 A/B 2) A 关注 B + 注册推送设备 3) 未带 token 导出 401
# 4) A 导出:profile/counts/following/devices 齐全且含 B 5) B 的导出互相独立
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"

function Register-User([string]$tag) {
    $email = "exp-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    try {
        $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
            -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
        return @{ token = $reg.data.accessToken; email = $email }
    } catch { Write-Host "register failed: $_"; exit 1 }
}

# ---- 1. 两用户 ----
$a = Register-User "alice"; $b = Register-User "bob"
$bMe = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $($b.token)" }
$bId = $bMe.data.id; $bName = $bMe.data.username
Write-Host "[1] users registered (B=$bId @$bName)"

# ---- 2. A 关注 B + 注册设备 ----
Invoke-RestMethod -Uri "$base/users/$bId/follow" -Method Post -Headers @{ Authorization = "Bearer $($a.token)" } | Out-Null
Invoke-RestMethod -Uri "$base/devices/register" -Method Post -Headers @{ Authorization = "Bearer $($a.token)" } `
    -ContentType "application/json" -Body (@{ platform = "web"; pushToken = "e2e-token-$((Get-Random))" } | ConvertTo-Json) | Out-Null
Write-Host "[2] A followed B and registered a device"

# ---- 3. 未认证导出 401 ----
try {
    Invoke-RestMethod -Uri "$base/users/me/export" -Method Get | Out-Null
    Write-Host "FAIL: unauthenticated export should fail"; exit 1
} catch {
    $code = $_.Exception.Response.StatusCode.value__
    if ($code -ne 401) { Write-Host "FAIL: unauthenticated export expected 401, got $code"; exit 1 }
}
Write-Host "[3] unauthenticated export -> 401"

# ---- 4. A 导出内容断言 ----
$exp = Invoke-RestMethod -Uri "$base/users/me/export" -Method Get -Headers @{ Authorization = "Bearer $($a.token)" }
$d = $exp.data
if (!$d.profile.id) { Write-Host "FAIL: profile.id missing"; exit 1 }
if ($d.counts.following -lt 1) { Write-Host "FAIL: counts.following < 1"; exit 1 }
if ($d.counts.devices -lt 1) { Write-Host "FAIL: counts.devices < 1"; exit 1 }
if ($d.following -notcontains $bName) { Write-Host "FAIL: following list missing B ($bName)"; exit 1 }
if ($d.devices.Count -lt 1) { Write-Host "FAIL: devices array empty"; exit 1 }
foreach ($k in @("videos","comments","likes","favorites","conversations","messages","notifications","reports","lives")) {
    if ($null -eq $d.$k) { Write-Host "FAIL: missing section $k"; exit 1 }
}
Write-Host "[4] A export ok (profile + counts + following contains B + devices + all sections present)"

# ---- 5. B 的导出独立(不应包含 A)----
$expB = Invoke-RestMethod -Uri "$base/users/me/export" -Method Get -Headers @{ Authorization = "Bearer $($b.token)" }
if ($expB.data.profile.id -eq $d.profile.id) { Write-Host "FAIL: B export returned A's profile"; exit 1 }
if ($expB.data.counts.followers -lt 1) { Write-Host "FAIL: B counts.followers < 1 (A follows B)"; exit 1 }
Write-Host "[5] B export independent, followers count ok"

Write-Host "E2E EXPORT PASS"