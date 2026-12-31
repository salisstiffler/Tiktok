# 弹幕持久化 E2E(阶段 6d):
# 1) 注册主播 A、观众 B、观众 C 2) A 开播 3) B/C 通过 REST 发弹幕(限速校验)
# 4) B 充值并发礼物(礼物弹幕同样落库) 5) GET /live/{id}/messages 含全部弹幕且 id 为数据库值
# 6) A 下播 7) 下播后历史仍可查(持久化验证) 8) DB 中 live_messages 行数一致
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"

function Register-User([string]$tag) {
    $email = "lcp-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
        -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
    return $reg.data.accessToken
}

function Auth($token) { @{ Authorization = "Bearer $token" } }

# ---- 1. 三用户 ----
$aToken = Register-User "anchor"; $bToken = Register-User "viewer1"; $cToken = Register-User "viewer2"
$aId = (Invoke-RestMethod -Uri "$base/users/me" -Headers (Auth $aToken)).data.id
$bId = (Invoke-RestMethod -Uri "$base/users/me" -Headers (Auth $bToken)).data.id
Write-Host "[1] users registered (anchor=$aId)"

# ---- 2. A 开播 ----
$live = Invoke-RestMethod -Uri "$base/live" -Method Post -Headers (Auth $aToken) -ContentType "application/json" `
    -Body (@{ title = "lcp-test-$((Get-Random))" } | ConvertTo-Json)
$liveId = $live.data.id
Write-Host "[2] live created id=$liveId"

# ---- 3. B/C 发弹幕 ----
$m1 = Invoke-RestMethod -Uri "$base/live/$liveId/messages" -Method Post -Headers (Auth $bToken) -ContentType "application/json" `
    -Body (@{ content = "hello persist" } | ConvertTo-Json)
if (!$m1.data.id) { Write-Host "FAIL: chat message has no id"; exit 1 }
Start-Sleep -Milliseconds 600
$m2 = Invoke-RestMethod -Uri "$base/live/$liveId/messages" -Method Post -Headers (Auth $cToken) -ContentType "application/json" `
    -Body (@{ content = "hi from C" } | ConvertTo-Json)
Write-Host "[3] chats sent (ids=$($m1.data.id), $($m2.data.id))"

# ---- 4. B 充值并发礼物 ----
Invoke-RestMethod -Uri "$base/wallet/recharge" -Method Post -Headers (Auth $bToken) -ContentType "application/json" `
    -Body (@{ amount = 1000 } | ConvertTo-Json) | Out-Null
$catalog = Invoke-RestMethod -Uri "$base/gifts" -Headers (Auth $bToken)
$giftId = $catalog.data[0].id
$gift = Invoke-RestMethod -Uri "$base/live/$liveId/gifts" -Method Post -Headers (Auth $bToken) -ContentType "application/json" `
    -Body (@{ giftId = $giftId; count = 2 } | ConvertTo-Json)
if (!$gift.data.message.id) { Write-Host "FAIL: gift message has no id"; exit 1 }
Write-Host "[4] gift sent (msg id=$($gift.data.message.id), balance=$($gift.data.balance))"

# ---- 5. 历史回放(REST) ----
$hist = Invoke-RestMethod -Uri "$base/live/$liveId/messages?limit=50" -Headers (Auth $cToken)
$items = $hist.data
if ($items.Count -ne 3) { Write-Host "FAIL: expected 3 messages, got $($items.Count)"; exit 1 }
if ($items[0].content -ne "hello persist" -or $items[-1].giftName -eq $null) {
    Write-Host "FAIL: order or gift fields wrong"; exit 1
}
Write-Host "[5] history ok: $($items.Count) messages, last is gift '$($items[-1].content)'"

# ---- 6. 下播 ----
Invoke-RestMethod -Uri "$base/live/$liveId/end" -Method Post -Headers (Auth $aToken) | Out-Null
Write-Host "[6] live ended"

# ---- 7. 下播后历史仍可查 ----
$hist2 = Invoke-RestMethod -Uri "$base/live/$liveId/messages?limit=50" -Headers (Auth $cToken)
if ($hist2.data.Count -ne 3) { Write-Host "FAIL: history lost after end ($($hist2.data.Count))"; exit 1 }
Write-Host "[7] history persisted after live ended"

# ---- 8. DB 行数核对 ----
$dbCount = (docker exec ripple-postgres psql -U ripple -d ripple -t -A -c "SELECT count(*) FROM live_messages WHERE live_id=$liveId").Trim()
if ($dbCount -ne "3") { Write-Host "FAIL: db count=$dbCount expected 3"; exit 1 }
Write-Host "[8] db live_messages rows=3 for live $liveId"

Write-Host "E2E LIVECHAT PERSIST PASS"