# 账号封禁 E2E(阶段 7d):
# 1) 注册 A/B 2) 管理端点鉴权:无 key / 错 key 均 403
# 3) 管理员封禁 B(带原因) 4) B 的存量 access token 立即 403;登录 403;refresh 失效
# 5) 封禁不存在的用户 404 6) 解封后 B 恢复登录,status=active
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"
$adminKey = if ($env:ADMIN_API_KEY) { $env:ADMIN_API_KEY } else { "ripple-admin-dev-key" }

function Register-User([string]$tag) {
    $email = "adm-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    try {
        $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
            -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
        return @{ token = $reg.data.accessToken; refresh = $reg.data.refreshToken; email = $email }
    } catch { Write-Host "register failed: $_"; exit 1 }
}

function Expect-HttpError([string]$method, [string]$uri, [hashtable]$headers, $body) {
    try {
        if ($body) {
            Invoke-RestMethod -Uri $uri -Method $method -Headers $headers `
                -ContentType "application/json" -Body ($body | ConvertTo-Json) | Out-Null
        } else {
            Invoke-RestMethod -Uri $uri -Method $method -Headers $headers | Out-Null
        }
        Write-Host "FAIL: expected error from $method $uri"; exit 1
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if (-not $code) { Write-Host "FAIL: no HTTP status: $_"; exit 1 }
        return $code
    }
}

# ---- 1. 两用户 ----
$a = Register-User "alice"; $b = Register-User "bob"
$bMe = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $($b.token)" }
$bId = $bMe.data.id
Write-Host "[1] users registered (B=$bId)"

# ---- 2. 管理端点鉴权 ----
$c1 = Expect-HttpError "Post" "$base/admin/users/$bId/ban" @{} @{ reason = "no key" }
if ($c1 -ne 403) { Write-Host "FAIL: no-key ban expected 403, got $c1"; exit 1 }
$c2 = Expect-HttpError "Post" "$base/admin/users/$bId/ban" @{ "X-Admin-Key" = "wrong-key" } @{ reason = "bad key" }
if ($c2 -ne 403) { Write-Host "FAIL: bad-key ban expected 403, got $c2"; exit 1 }
Write-Host "[2] admin auth rejected (no key=403, bad key=403)"

# ---- 3. 封禁 B ----
$hdr = @{ "X-Admin-Key" = $adminKey }
$banRes = Invoke-RestMethod -Uri "$base/admin/users/$bId/ban" -Method Post -Headers $hdr `
    -ContentType "application/json" -Body (@{ reason = "e2e spam test" } | ConvertTo-Json)
if ($banRes.data.status -ne "banned") { Write-Host "FAIL: ban result $($banRes | ConvertTo-Json -Compress)"; exit 1 }
Write-Host "[3] B banned by admin"

# ---- 4. B 立即失效:存量 token / 登录 / refresh ----
$c3 = Expect-HttpError "Get" "$base/users/me" @{ Authorization = "Bearer $($b.token)" } $null
if ($c3 -ne 403) { Write-Host "FAIL: banned token expected 403, got $c3"; exit 1 }
$c4 = Expect-HttpError "Post" "$base/auth/login" @{} @{ identifier = $b.email; password = "Test1234!" }
if ($c4 -ne 403) { Write-Host "FAIL: banned login expected 403, got $c4"; exit 1 }
$c5 = Expect-HttpError "Post" "$base/auth/refresh" @{} @{ refreshToken = $b.refresh }
if ($c5 -ne 401 -and $c5 -ne 403) { Write-Host "FAIL: banned refresh expected 401/403, got $c5"; exit 1 }
Write-Host "[4] B fully blocked (token=403, login=403, refresh=$c5)"

# ---- 5. 封禁不存在的用户 ----
$c6 = Expect-HttpError "Post" "$base/admin/users/999999999/ban" $hdr @{ reason = "ghost" }
if ($c6 -ne 404) { Write-Host "FAIL: ban ghost expected 404, got $c6"; exit 1 }
Write-Host "[5] ban missing user -> 404"

# ---- 6. 解封后恢复 ----
$unbanRes = Invoke-RestMethod -Uri "$base/admin/users/$bId/unban" -Method Post -Headers $hdr
if ($unbanRes.data.status -ne "active") { Write-Host "FAIL: unban result"; exit 1 }
$login2 = Invoke-RestMethod -Uri "$base/auth/login" -Method Post -ContentType "application/json" `
    -Body (@{ identifier = $b.email; password = "Test1234!" } | ConvertTo-Json)
$me2 = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $($login2.data.accessToken)" }
if ($me2.data.status -ne "active") { Write-Host "FAIL: status after unban = $($me2.data.status)"; exit 1 }
Write-Host "[6] unban ok, B logged in again, status=active"

Write-Host "E2E ADMIN PASS"