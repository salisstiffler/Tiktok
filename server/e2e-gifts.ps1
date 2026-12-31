# 直播礼物 E2E(阶段 6c):
# 1) 注册主播+观众 2) 开播 3) 礼物目录 4) 钱包初始余额 0
# 5) 充值 1000 6) 观众送玫瑰x3 → 扣 30 + WS 礼物弹幕广播 + 主播入账
# 7) DB 持久化记录 8) 错误分支(送自己/余额不足/数量非法/下播后)
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"

function Register-User([string]$tag) {
    $email = "gift-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    try {
        $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
            -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
        return $reg.data.accessToken
    } catch { Write-Host "register failed: $_"; exit 1 }
}

function Connect-LiveWs([string]$token, [string]$liveId) {
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $u = [Uri]("ws://127.0.0.1:18080/api/v1/ws/live?token=" + [System.Uri]::EscapeDataString($token) + "&liveId=" + $liveId)
    $ws.ConnectAsync($u, [System.Threading.CancellationToken]::None).Wait()
    return $ws
}

function Receive-Frame([System.Net.WebSockets.WebSocket]$ws, [int]$timeoutMs = 5000) {
    $buf = New-Object byte[] 65536
    $sb = New-Object System.Text.StringBuilder
    $cbs = New-Object System.Threading.CancellationTokenSource($timeoutMs)
    try {
        do {
            $seg = [ArraySegment[byte]]::new($buf)
            $res = $ws.ReceiveAsync($seg, $cbs.Token).Result
            if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { return "<CLOSED>" }
            $sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count)) | Out-Null
        } while (-not $res.EndOfMessage)
        return $sb.ToString()
    } finally { $cbs.Dispose() }
}

# 期望失败的 REST 调用:返回错误响应对象;成功则 FAIL
function Expect-HttpError([string]$uri, [string]$token, [hashtable]$body) {
    try {
        $r = Invoke-RestMethod -Uri $uri -Method Post -Headers @{ Authorization = "Bearer $token" } `
            -ContentType "application/json" -Body ($body | ConvertTo-Json)
        Write-Host "FAIL: expected error, got success: $($r | ConvertTo-Json -Compress)"; exit 1
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if (-not $code) { Write-Host "FAIL: no HTTP status: $_"; exit 1 }
        return $code
    }
}

# 1. 主播与观众
$anchorToken = Register-User "anchor"
$viewerToken = Register-User "viewer"
Write-Host "[1] users registered"

# 2. 开播
$live = Invoke-RestMethod -Uri "$base/live" -Method Post -Headers @{ Authorization = "Bearer $anchorToken" } `
    -ContentType "application/json" -Body (@{ title = "E2E 礼物测试" } | ConvertTo-Json)
$liveId = $live.data.id
Write-Host "[2] live created: id=$liveId"

# 3. 礼物目录
$catalog = Invoke-RestMethod -Uri "$base/gifts" -Headers @{ Authorization = "Bearer $viewerToken" }
$gifts = @($catalog.data)
if ($gifts.Count -lt 6) { Write-Host "FAIL: catalog count=$($gifts.Count)"; exit 1 }
$rose = $gifts | Where-Object { $_.coinPrice -eq 10 } | Select-Object -First 1
$supercar = $gifts | Where-Object { $_.coinPrice -eq 1000 } | Select-Object -First 1
if (-not $rose -or -not $supercar) { Write-Host "FAIL: expected gifts missing"; exit 1 }
Write-Host "[3] catalog ok: count=$($gifts.Count) rose=$($rose.id) supercar=$($supercar.id)"

# 4. 钱包初始余额
$w = Invoke-RestMethod -Uri "$base/wallet" -Headers @{ Authorization = "Bearer $viewerToken" }
if ($w.data.balance -ne 0) { Write-Host "FAIL: initial balance=$($w.data.balance)"; exit 1 }
Write-Host "[4] initial balance=0"

# 5. 充值
$w = Invoke-RestMethod -Uri "$base/wallet/recharge" -Method Post -Headers @{ Authorization = "Bearer $viewerToken" } `
    -ContentType "application/json" -Body (@{ amount = 1000 } | ConvertTo-Json)
if ($w.data.balance -ne 1000) { Write-Host "FAIL: after recharge balance=$($w.data.balance)"; exit 1 }
Write-Host "[5] recharge ok: balance=1000"

# 6. 观众送玫瑰 x3 → 主播 WS 收礼物弹幕 + 余额扣减 + 主播入账
$wsA = Connect-LiveWs $anchorToken $liveId
$null = Receive-Frame $wsA  # connected 帧
$r = Invoke-RestMethod -Uri "$base/live/$liveId/gifts" -Method Post -Headers @{ Authorization = "Bearer $viewerToken" } `
    -ContentType "application/json" -Body (@{ giftId = $rose.id; count = 3 } | ConvertTo-Json)
if ($r.data.message.giftName -ne $rose.name -or $r.data.message.giftCount -ne 3) { Write-Host "FAIL: gift message: $($r | ConvertTo-Json -Compress)"; exit 1 }
if ($r.data.balance -ne 970) { Write-Host "FAIL: sender balance=$($r.data.balance), expect 970"; exit 1 }
$raw = Receive-Frame $wsA 8000
if ($raw -eq "<CLOSED>") { Write-Host "FAIL: anchor ws closed before gift frame"; exit 1 }
$f = $raw | ConvertFrom-Json
if ($f.type -ne "chat" -or $f.data.giftName -ne $rose.name -or $f.data.giftCount -ne 3) { Write-Host "FAIL: ws gift frame: $raw"; exit 1 }
$w = Invoke-RestMethod -Uri "$base/wallet" -Headers @{ Authorization = "Bearer $anchorToken" }
if ($w.data.balance -ne 30) { Write-Host "FAIL: anchor balance=$($w.data.balance), expect 30"; exit 1 }
Write-Host "[6] gift send ok: broadcast + balance 970/30"

# 7. DB 持久化记录
$cnt = (docker exec ripple-postgres psql -U ripple -d ripple -t -A -c "select count(*) from live_gifts where live_id = $liveId").Trim()
$sum = (docker exec ripple-postgres psql -U ripple -d ripple -t -A -c "select coin_total from live_gifts where live_id = $liveId").Trim()
if ($cnt -ne "1" -or $sum -ne "30") { Write-Host "FAIL: db record count=$cnt coin_total=$sum"; exit 1 }
Write-Host "[7] db record ok: count=1 coin_total=30"

# 8. 错误分支
$code = Expect-HttpError "$base/live/$liveId/gifts" $anchorToken @{ giftId = $rose.id; count = 1 }
Write-Host "[8a] gift to self rejected: HTTP $code"
$code = Expect-HttpError "$base/live/$liveId/gifts" $viewerToken @{ giftId = $supercar.id; count = 1 }
Write-Host "[8b] insufficient balance rejected: HTTP $code"
$code = Expect-HttpError "$base/live/$liveId/gifts" $viewerToken @{ giftId = $rose.id; count = 0 }
Write-Host "[8c] invalid count rejected: HTTP $code"
$code = Expect-HttpError "$base/live/$liveId/gifts" $viewerToken @{ giftId = "999999"; count = 1 }
Write-Host "[8d] unknown gift rejected: HTTP $code"

# 9. 下播后不可送礼
$null = Invoke-RestMethod -Uri "$base/live/$liveId/end" -Method Post -Headers @{ Authorization = "Bearer $anchorToken" }
$code = Expect-HttpError "$base/live/$liveId/gifts" $viewerToken @{ giftId = $rose.id; count = 1 }
Write-Host "[9] gift after end rejected: HTTP $code"

$wsA.Dispose()
Write-Host "E2E GIFTS PASS"