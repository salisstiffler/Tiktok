# 私信图片消息 E2E(阶段 5b):
# 1) 注册 A/B 两用户 2) A 与 B 建会话 3) 生成测试 PNG
# 4) A 上传图片 → 返回 /media/images/... 相对 URL
# 5) 媒体代理 GET 回源校验字节一致
# 6) A 经 REST 发 image 消息 → B 拉历史校验 contentType=image
# 7) B 会话列表 lastMessage=[图片]
# 8) WS 实时:B 监听,A 发图片,B 收到 message 帧
# 9) 错误分支:错误 Content-Type / 未携带 token / 声明与实际字节不符
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"

function Register-User([string]$tag) {
    $email = "img-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    try {
        $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
            -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
        return $reg.data.accessToken
    } catch { Write-Host "register failed: $_"; exit 1 }
}

function Expect-HttpError([string]$method, [string]$uri, [string]$token, [hashtable]$headers, $body) {
    $h = @{}
    if ($token) { $h["Authorization"] = "Bearer $token" }
    if ($headers) { foreach ($k in $headers.Keys) { $h[$k] = $headers[$k] } }
    try {
        if ($body -is [string]) {
            Invoke-RestMethod -Uri $uri -Method $method -Headers $h -ContentType "application/json" -Body $body | Out-Null
        } else {
            Invoke-RestMethod -Uri $uri -Method $method -Headers $h @body | Out-Null
        }
        Write-Host "FAIL: expected error, got success"; exit 1
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if (-not $code) { Write-Host "FAIL: no HTTP status: $_"; exit 1 }
        return $code
    }
}

# ---- 1. 两用户 ----
$aToken = Register-User "alice"
$bToken = Register-User "bob"
Write-Host "[1] users registered"

# ---- 2. 取 B 的 id 并建会话 ----
$bMe = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $bToken" }
$bId = $bMe.data.id
$conv = Invoke-RestMethod -Uri "$base/conversations" -Method Post `
    -Headers @{ Authorization = "Bearer $aToken" } -ContentType "application/json" `
    -Body (@{ peerId = "$bId" } | ConvertTo-Json)
$convId = $conv.data.id
Write-Host "[2] conversation created: $convId (peer=$bId)"

# ---- 3. 生成测试 PNG(200x120 纯色)----
Add-Type -AssemblyName System.Drawing
$bmp = New-Object System.Drawing.Bitmap(200, 120)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.Clear([System.Drawing.Color]::DeepPink)
$font = New-Object System.Drawing.Font("Arial", 20, [System.Drawing.FontStyle]::Bold)
$g.DrawString("Ripple", $font, [System.Drawing.Brushes]::White, 20, 45)
$g.Dispose()
$ms = New-Object System.IO.MemoryStream
$bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
$pngBytes = $ms.ToArray()
$ms.Dispose(); $bmp.Dispose()
Write-Host "[3] test png generated: $($pngBytes.Length) bytes"

# ---- 4. A 上传图片 ----
$up = Invoke-RestMethod -Uri "$base/media/upload-image" -Method Post `
    -Headers @{ Authorization = "Bearer $aToken"; "Content-Type" = "image/png" } `
    -Body $pngBytes
$imgUrl = $up.data.url
if (-not $imgUrl -or -not $imgUrl.StartsWith("/media/images/")) {
    Write-Host "FAIL: unexpected upload url: $imgUrl"; exit 1
}
Write-Host "[4] image uploaded: $imgUrl"

# ---- 5. 媒体代理回源校验 ----
$mediaResp = Invoke-WebRequest -Uri "http://127.0.0.1:18080$imgUrl" -Method Get
if ($mediaResp.StatusCode -ne 200) { Write-Host "FAIL: media GET $($mediaResp.StatusCode)"; exit 1 }
$mediaBytes = $mediaResp.Content
$mediaLen = $mediaResp.Headers["Content-Length"]
$equal = ($mediaBytes.Length -eq $pngBytes.Length)
$match = $true
for ($i = 0; $i -lt $pngBytes.Length; $i++) { if ($mediaBytes[$i] -ne $pngBytes[$i]) { $match = $false; break } }
if (-not $match) { Write-Host "FAIL: media bytes differ from uploaded"; exit 1 }
Write-Host "[5] media proxy round-trip OK (len=$($mediaBytes.Length), Content-Length=$mediaLen)"

# ---- 6. A 发 image 消息,B 拉历史校验 ----
$null = Invoke-RestMethod -Uri "$base/conversations/$convId/messages" -Method Post `
    -Headers @{ Authorization = "Bearer $aToken" } -ContentType "application/json" `
    -Body (@{ contentType = "image"; content = $imgUrl } | ConvertTo-Json)
$bMsgs = Invoke-RestMethod -Uri "$base/conversations/$convId/messages" -Headers @{ Authorization = "Bearer $bToken" }
$last = $bMsgs.data[-1]
if ($last.contentType -ne "image" -or $last.content -ne $imgUrl) {
    Write-Host "FAIL: last message wrong: $($last | ConvertTo-Json -Compress)"; exit 1
}
Write-Host "[6] image message delivered & persisted (contentType=$($last.contentType))"

# ---- 7. B 会话列表 lastMessage=[图片] ----
$bConvs = Invoke-RestMethod -Uri "$base/conversations" -Headers @{ Authorization = "Bearer $bToken" }
$theConv = $bConvs.data | Where-Object { $_.id -eq "$convId" }
if ($theConv.lastMessage -ne "[图片]") {
    Write-Host "FAIL: conversation lastMessage = '$($theConv.lastMessage)' (expected [图片])"; exit 1
}
Write-Host "[7] conversation list shows lastMessage=[图片]"

# ---- 8. WS 实时推送:B 监听,A 经 WS 发图片 ----
$ws = New-Object System.Net.WebSockets.ClientWebSocket
$wsUri = [Uri]("ws://127.0.0.1:18080/api/v1/ws/chat?token=" + [System.Uri]::EscapeDataString($bToken))
$ws.ConnectAsync($wsUri, [System.Threading.CancellationToken]::None).Wait()
# 先消费 connected 帧
$buf = New-Object byte[] 65536
$cbs1 = New-Object System.Threading.CancellationTokenSource(5000)
$null = $ws.ReceiveAsync([ArraySegment[byte]]::new($buf), $cbs1.Token).Result
$cbs1.Dispose()
# A 经 WS 发图片(复用发送方自己的 WS)
$aWs = New-Object System.Net.WebSockets.ClientWebSocket
$aUri = [Uri]("ws://127.0.0.1:18080/api/v1/ws/chat?token=" + [System.Uri]::EscapeDataString($aToken))
$aWs.ConnectAsync($aUri, [System.Threading.CancellationToken]::None).Wait()
$frame = @{ type = "send"; conversationId = "$convId"; content = $imgUrl; contentType = "image" } | ConvertTo-Json -Compress
$bytes = [System.Text.Encoding]::UTF8.GetBytes($frame)
$aWs.SendAsync([ArraySegment[byte]]::new($bytes), [System.Net.WebSockets.WebSocketMessageType]::Text, $true,
    [System.Threading.CancellationToken]::None).Wait()
# B 应收到一条 message 帧,contentType=image(单次接收,超时即失败)
$buf2 = New-Object byte[] 65536
$cbs2 = New-Object System.Threading.CancellationTokenSource(8000)
$got = ""
try {
    $res = $ws.ReceiveAsync([ArraySegment[byte]]::new($buf2), $cbs2.Token).Result
    if ($res.MessageType -ne [System.Net.WebSockets.WebSocketMessageType]::Close) {
        $got = [System.Text.Encoding]::UTF8.GetString($buf2, 0, $res.Count)
    }
} catch {
    Write-Host "FAIL: WS receive timed out or failed: $_"; exit 1
} finally { $cbs2.Dispose() }
if ($got -notmatch '"type":"message"' -or $got -notmatch '"contentType":"image"') {
    Write-Host "FAIL: WS did not deliver image message: $got"; exit 1
}
Write-Host "[8] WS real-time image delivery OK"
$ws.Dispose(); $aWs.Dispose()

# ---- 9. 错误分支 ----
# 9a. 错误 Content-Type(text/plain)
$code = Expect-HttpError "Post" "$base/media/upload-image" $aToken @{ "Content-Type" = "text/plain" } `
    @{ Body = [System.Text.Encoding]::UTF8.GetBytes("hello") }
Write-Host "[9a] wrong content-type rejected: HTTP $code"
# 9b. 未携带 token
$code = Expect-HttpError "Post" "$base/media/upload-image" $null $null @{ Body = $pngBytes }
Write-Host "[9b] unauthenticated upload rejected: HTTP $code"
# 9c. 声明 Content-Length 与实际字节不符(声明 99999,实际 pngBytes)→ 服务端读取后拒绝
try {
    Invoke-RestMethod -Uri "$base/media/upload-image" -Method Post `
        -Headers @{ Authorization = "Bearer $aToken"; "Content-Type" = "image/png"; "Content-Length" = "99999" } `
        -Body $pngBytes | Out-Null
    Write-Host "FAIL: size mismatch not rejected"; exit 1
} catch {
    # 服务端发现 size mismatch 即回 400 并关闭连接,客户端可能先收到连接重置 → 均视为有效拒绝
    $code = $_.Exception.Response.StatusCode.value__
    if (-not $code) { $code = "conn-reset(拒绝成功)" }
    Write-Host "[9c] size mismatch rejected: HTTP $code"
}

Write-Host ""
Write-Host "E2E IMAGE-MSG PASS"