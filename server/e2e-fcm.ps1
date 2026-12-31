# FCM 推送 E2E(阶段 8b):前置条件——服务端以 FCM 环境变量启动且指向 mock-fcm.ps1(19099):
#   FCM_PROJECT_ID=e2e-test
#   FCM_CREDENTIALS=<service account json 路径>
#   FCM_TOKEN_URI=http://127.0.0.1:19099/token
#   FCM_API_BASE=http://127.0.0.1:19099
# 流程:注册 A/B → B 注册 android+web 设备 → A 关注 B(触发通知推送)→
# 断言 mock 收到 /token 与 messages:send(仅 android 令牌),web 不发送;B 通知列表有 follow 记录。
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"
$mockLog = Join-Path $PSScriptRoot ".tmp\fcm-mock.log"

function Register-User([string]$tag) {
    $email = "fcm-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
        -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
    return $reg.data.accessToken
}
function Auth($token) { @{ Authorization = "Bearer $token" } }

# ---- 1. 用户与设备 ----
$aToken = Register-User "actor"; $bToken = Register-User "recipient"
$bId = (Invoke-RestMethod -Uri "$base/users/me" -Headers (Auth $bToken)).data.id
Invoke-RestMethod -Uri "$base/devices/register" -Method Post -Headers (Auth $bToken) -ContentType "application/json" `
    -Body (@{ platform = "android"; pushToken = "e2e-fcm-token-123" } | ConvertTo-Json) | Out-Null
Invoke-RestMethod -Uri "$base/devices/register" -Method Post -Headers (Auth $bToken) -ContentType "application/json" `
    -Body (@{ platform = "web"; pushToken = "e2e-web-token-999" } | ConvertTo-Json) | Out-Null
Write-Host "[1] users + devices registered (recipient=$bId)"

# ---- 2. A 关注 B → 通知 → FCM 分发 ----
Invoke-RestMethod -Uri "$base/users/$bId/follow" -Method Post -Headers (Auth $aToken) | Out-Null
Write-Host "[2] follow triggered"

# ---- 3. 断言 mock 收到推送(轮询最多 15s)----
$sendLine = $null
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 500
    if (Test-Path $mockLog) {
        $lines = @(Get-Content $mockLog -Encoding UTF8 | Where-Object { $_ -match "messages:send" })
        if ($lines.Count -ge 1) { $sendLine = $lines[0]; break }
    }
}
if (!$sendLine) { Write-Host "FAIL: mock received no messages:send"; exit 1 }
if ($sendLine -notmatch "e2e-fcm-token-123") { Write-Host "FAIL: send body missing android token: $sendLine"; exit 1 }
if ($sendLine -match "e2e-web-token-999") { Write-Host "FAIL: web token should not be sent via FCM"; exit 1 }
$tokenLine = @(Get-Content $mockLog -Encoding UTF8 | Where-Object { $_ -match "^/token\|" }) | Select-Object -First 1
if (!$tokenLine) { Write-Host "FAIL: mock received no /token request"; exit 1 }
if ($tokenLine -notmatch "grant_type") { Write-Host "FAIL: /token missing jwt-bearer grant"; exit 1 }
Write-Host "[3] mock FCM received token exchange + messages:send (android only)"

# ---- 4. 通知落库 ----
$notifs = Invoke-RestMethod -Uri "$base/notifications?type=follow" -Headers (Auth $bToken)
$follow = @($notifs.data.items) | Where-Object { $_.type -eq "follow" }
if ($follow.Count -lt 1) { Write-Host "FAIL: no follow notification for recipient"; exit 1 }
Write-Host "[4] follow notification persisted"

Write-Host "E2E FCM PASS"