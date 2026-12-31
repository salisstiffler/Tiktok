# 青少年模式 E2E(阶段 7f):
# 1) 注册 A/B 2) A 开播前的对照:B 开播 3) 错 PIN 开启失败 4) A 开启青少年模式
# 5) A 再开播 403 6) A 给 B 的直播送礼 400 7) A 发私信 403
# 8) 错 PIN 关闭失败 → 正确 PIN 关闭 9) 关闭后开播/送礼/私信全部恢复
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"

function Register-User([string]$tag) {
    $email = "teen-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    try {
        $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
            -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
        $token = $reg.data.accessToken
        $me = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $token" }
        return @{ token = $token; id = $me.data.id; email = $email }
    } catch { Write-Host "register failed: $_"; exit 1 }
}

function Expect-HttpError([scriptblock]$action, [int]$expected, [string]$label) {
    try {
        & $action | Out-Null
        Write-Host "FAIL: $label expected $expected but succeeded"; exit 1
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if ($code -ne $expected) { Write-Host "FAIL: $label expected $expected got $code"; exit 1 }
    }
}

function Post-Json([string]$url, [string]$token, [hashtable]$body) {
    Invoke-RestMethod -Uri $url -Method Post -Headers @{ Authorization = "Bearer $token" } `
        -ContentType "application/json" -Body ($body | ConvertTo-Json)
}

# ---- 1. 两用户 ----
$a = Register-User "teenA"; $b = Register-User "teenB"
Write-Host "[1] users registered (A=$($a.id) B=$($b.id))"

# ---- 2. 对照:B 开播 + 充值 ----
$bLive = Post-Json "$base/live" $b.token @{ title = "teen-control" }
$bLiveId = $bLive.data.id
Post-Json "$base/wallet/recharge" $b.token @{ amount = 1000 } | Out-Null
Write-Host "[2] B created live $bLiveId and recharged"

# ---- 3. 错 PIN(非 4 位数字)开启应 400 ----
Expect-HttpError { Post-Json "$base/users/me/teen-mode" $a.token @{ action = "enable"; pin = "12a" } } 400 "enable with bad pin"
Write-Host "[3] bad pin rejected -> 400"

# ---- 4. A 开启青少年模式 ----
$r = Post-Json "$base/users/me/teen-mode" $a.token @{ action = "enable"; pin = "1234" }
if ("$($r.data.teenMode)".ToLower() -ne "true") { Write-Host "FAIL: enable did not turn on"; exit 1 }
$me = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $($a.token)" }
if (!$me.data.teenMode) { Write-Host "FAIL: /users/me teenMode not true"; exit 1 }
Write-Host "[4] A teen mode enabled (pin 1234)"

# ---- 5. A 再开播应 403 ----
Expect-HttpError { Post-Json "$base/live" $a.token @{ title = "teen-blocked" } } 403 "create live in teen mode"
Write-Host "[5] A cannot create live in teen mode -> 403"

# ---- 6. A 给 B 的直播送礼应 400 ----
$gifts = Invoke-RestMethod -Uri "$base/gifts" -Headers @{ Authorization = "Bearer $($b.token)" }
$giftId = $gifts.data[0].id
Post-Json "$base/wallet/recharge" $a.token @{ amount = 1000 } | Out-Null
Expect-HttpError { Post-Json "$base/live/$bLiveId/gifts" $a.token @{ giftId = $giftId; count = 1 } } 400 "gift in teen mode"
Write-Host "[6] A cannot gift in teen mode -> 400"

# ---- 7. B 开 A 的会话,A 发消息应 403 ----
$conv = Post-Json "$base/conversations" $b.token @{ peerId = $a.id }
$convId = $conv.data.id
Expect-HttpError { Post-Json "$base/conversations/$convId/messages" $a.token @{ contentType = "text"; content = "hello" } } 403 "send dm in teen mode"
Write-Host "[7] A cannot send DM in teen mode -> 403"

# ---- 8. 错 PIN 关闭 400 → 正确 PIN 关闭 ----
Expect-HttpError { Post-Json "$base/users/me/teen-mode" $a.token @{ action = "disable"; pin = "9999" } } 400 "disable with wrong pin"
$r = Post-Json "$base/users/me/teen-mode" $a.token @{ action = "disable"; pin = "1234" }
if ("$($r.data.teenMode)".ToLower() -ne "false") { Write-Host "FAIL: disable did not turn off"; exit 1 }
Write-Host "[8] wrong pin rejected -> 400; correct pin disabled"

# ---- 9. 关闭后恢复:开播 + 送礼 + 私信 ----
$aLive = Post-Json "$base/live" $a.token @{ title = "teen-after" }
Post-Json "$base/live/$bLiveId/gifts" $a.token @{ giftId = $giftId; count = 1 } | Out-Null
Post-Json "$base/conversations/$convId/messages" $a.token @{ contentType = "text"; content = "recovered" } | Out-Null
Write-Host "[9] after disable: live ($($aLive.data.id)), gift and DM all restored"

Write-Host "E2E TEEN PASS"