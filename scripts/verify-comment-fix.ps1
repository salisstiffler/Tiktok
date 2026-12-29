# verify-comment-fix.ps1 — 评论计数器修复专项验证
# 用法: pwsh -NoProfile -File scripts/verify-comment-fix.ps1 [-Base http://localhost:18080]
param([string]$Base = "http://localhost:18080")
$ErrorActionPreference = "Stop"

function Api($method, $path, $body, $token) {
    $headers = @{}
    if ($token) { $headers["Authorization"] = "Bearer $token" }
    # 注意:不能用 $bytes = if(...) { GetBytes() } —— if 表达式会枚举 byte[] 成 object[],
    # 导致 IRM 把字节数组转成十进制文本发送。必须普通 if + 直接赋值。
    $bytes = $null
    if ($null -ne $body) { $json = $body | ConvertTo-Json; $bytes = [System.Text.Encoding]::UTF8.GetBytes($json) }
    return Invoke-RestMethod -Uri "$Base$path" -Method $method -ContentType "application/json; charset=utf-8" -Body $bytes -Headers $headers
}

$pass = 0; $fail = 0
function Check($name, $cond) {
    if ($cond) { $script:pass++; Write-Host "PASS  $name" -ForegroundColor Green }
    else { $script:fail++; Write-Host "FAIL  $name" -ForegroundColor Red }
}

# 1. 登录
$login = Api Post "/api/v1/auth/sms/login" @{ phone = "+8613900001111"; code = "000000" } $null
$token = $login.data.accessToken
Check "登录成功" ($login.code -eq 0 -and $token)

# 2. 初始 commentCount
$v0 = (Api Get "/api/v1/videos/1" $null $token).data.commentCount
Write-Host "      初始 commentCount=$v0"

# 3. 创建评论 → +1
$c = Api Post "/api/v1/videos/1/comments" @{ content = "counter fix 验证 $(Get-Random)" } $token
$cid = $c.data.id
$v1 = (Api Get "/api/v1/videos/1" $null $token).data.commentCount
Check "创建评论后 commentCount+1 ($v0 -> $v1)" ($v1 -eq $v0 + 1)

# 4. 删除评论 → -1、列表不可见、DB 状态 deleted
$null = Api Delete "/api/v1/comments/$cid" $null $token
$v2 = (Api Get "/api/v1/videos/1" $null $token).data.commentCount
$items = (Api Get "/api/v1/videos/1/comments" $null $token).data.items
Check "删除评论后 commentCount 复原 ($v1 -> $v2)" ($v2 -eq $v0)
Check "删除后评论列表不含该评论" (-not ($items | Where-Object { $_.id -eq $cid }))

# 5. 重复删除幂等(不重复扣减)
$dup = $true
try { Api Delete "/api/v1/comments/$cid" $null $token | Out-Null } catch { $dup = $false }
$v3 = (Api Get "/api/v1/videos/1" $null $token).data.commentCount
Check "重复删除幂等且计数不变" ($dup -and $v3 -eq $v2)

# 6. 畸形 JSON → 400/1001(而非 5000)
$bad = $true; $badCode = $null
try {
    Invoke-RestMethod -Uri "$Base/api/v1/auth/sms/login" -Method Post -ContentType "application/json" -Body '{"phone":' | Out-Null
} catch {
    $resp = $_.ErrorDetails.Message
    if ($resp) { $badCode = ($resp | ConvertFrom-Json).code }
    $bad = $false
}
Check "畸形 JSON 返回 400/1001 而非 5000" ($badCode -eq 1001)

Write-Host ""
Write-Host "=== 结果: PASS=$pass FAIL=$fail ==="
if ($fail -gt 0) { exit 1 }