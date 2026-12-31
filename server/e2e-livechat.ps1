# 直播弹幕 E2E(阶段 6b):
# 1) 注册主播+观众 2) 开播 3) 主播 WS 入房(connected+history)
# 4) 主播发弹幕→广播回显 5) 空内容→error 帧 6) ping→pong
# 7) 观众入房→history 含弹幕 8) REST 历史兜底 9) 下播→观众收 live-ended
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"

function Register-User([string]$tag) {
    $email = "livechat-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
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

function Send-Frame([System.Net.WebSockets.WebSocket]$ws, [string]$text) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
    $seg = [ArraySegment[byte]]::new($bytes)
    $ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [System.Threading.CancellationToken]::None).Wait()
}

# 1. 主播与观众
$anchorToken = Register-User "anchor"
$viewerToken = Register-User "viewer"
Write-Host "[1] users registered"

# 2. 开播
$live = Invoke-RestMethod -Uri "$base/live" -Method Post -Headers @{ Authorization = "Bearer $anchorToken" } `
    -ContentType "application/json" -Body (@{ title = "E2E 弹幕测试" } | ConvertTo-Json)
$liveId = $live.data.id
Write-Host "[2] live created: id=$liveId"

# 3. 主播入房
$wsA = Connect-LiveWs $anchorToken $liveId
$f = Receive-Frame $wsA | ConvertFrom-Json
if ($f.type -ne "connected") { Write-Host "FAIL: expect connected, got $f"; exit 1 }
if (@($f.history).Count -ne 0) { Write-Host "FAIL: history should be empty"; exit 1 }
Write-Host "[3] anchor joined: connected + history=0"

# 4. 主播发弹幕 → 广播回显
Send-Frame $wsA '{"type":"chat","content":"你好弹幕"}'
$f = Receive-Frame $wsA | ConvertFrom-Json
if ($f.type -ne "chat" -or $f.data.content -ne "你好弹幕") { Write-Host "FAIL: broadcast echo: $f"; exit 1 }
if (-not $f.data.username -or -not $f.data.id) { Write-Host "FAIL: chat frame missing fields: $f"; exit 1 }
Write-Host "[4] chat broadcast ok: id=$($f.data.id) user=$($f.data.username)"

# 5. 空内容 → error 帧
Send-Frame $wsA '{"type":"chat","content":""}'
$f = Receive-Frame $wsA | ConvertFrom-Json
if ($f.type -ne "error") { Write-Host "FAIL: expect error frame, got $f"; exit 1 }
Write-Host "[5] empty content rejected: $($f.data.message)"

# 6. ping → pong
Send-Frame $wsA '{"type":"ping"}'
$f = Receive-Frame $wsA | ConvertFrom-Json
if ($f.type -ne "pong") { Write-Host "FAIL: expect pong, got $f"; exit 1 }
Write-Host "[6] ping/pong ok"

# 7. 观众入房 → history 含 1 条
$wsB = Connect-LiveWs $viewerToken $liveId
Start-Sleep -Milliseconds 300
$f = Receive-Frame $wsB | ConvertFrom-Json
if ($f.type -ne "connected") { Write-Host "FAIL: viewer connected frame: $f"; exit 1 }
if (@($f.history).Count -ne 1 -or $f.history[0].content -ne "你好弹幕") { Write-Host "FAIL: viewer history: $($f.history | ConvertTo-Json -Compress)"; exit 1 }
Write-Host "[7] viewer joined: history=1"

# 8. REST 历史兜底
$hist = Invoke-RestMethod -Uri "$base/live/$liveId/messages" -Headers @{ Authorization = "Bearer $viewerToken" }
if (@($hist.data).Count -ne 1) { Write-Host "FAIL: REST history count=$(@($hist.data).Count)"; exit 1 }
Write-Host "[8] REST history ok: count=1"

# 8b. REST 发送兜底:观众经 REST 发弹幕 → 广播(含 wsB)→ 历史 +1
$restMsg = Invoke-RestMethod -Uri "$base/live/$liveId/messages" -Method Post `
    -Headers @{ Authorization = "Bearer $viewerToken" } -ContentType "application/json" `
    -Body (@{ content = "rest fallback msg" } | ConvertTo-Json)
if ($restMsg.data.content -ne "rest fallback msg") { Write-Host "FAIL: REST send: $restMsg"; exit 1 }
$hist = Invoke-RestMethod -Uri "$base/live/$liveId/messages" -Headers @{ Authorization = "Bearer $viewerToken" }
if (@($hist.data).Count -ne 2) { Write-Host "FAIL: history after REST send count=$(@($hist.data).Count)"; exit 1 }
Write-Host "[8b] REST send + broadcast + history ok: count=2"

# 9. 下播 → 观众收 live-ended(先排空缓冲帧:8b 的广播也在 wsB 队列里)
$null = Invoke-RestMethod -Uri "$base/live/$liveId/end" -Method Post -Headers @{ Authorization = "Bearer $anchorToken" }
$got = $false
for ($i = 0; $i -lt 5 -and -not $got; $i++) {
    $raw = Receive-Frame $wsB 8000
    if ($raw -eq "<CLOSED>") { break }
    $f = $raw | ConvertFrom-Json
    if ($f.type -eq "live-ended") { $got = $true }
}
if (-not $got) { Write-Host "FAIL: expect live-ended"; exit 1 }
Write-Host "[9] live-ended broadcast ok"

$wsA.Dispose(); $wsB.Dispose()
Write-Host "E2E LIVECHAT PASS"
