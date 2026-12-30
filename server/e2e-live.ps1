$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Net.Http
$base = "http://127.0.0.1:18080/api/v1"
$video = "E:\ppx\server\test-clip.mp4"

# 1. 注册/登录测试用户
$email = "live-e2e-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
$token = $null
try {
    $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
        -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
    $token = $reg.data.accessToken
    Write-Host "[1] register ok"
} catch { Write-Host "[1] register failed: $_" }
if (-not $token) {
    $login = Invoke-RestMethod -Uri "$base/auth/login" -Method Post -ContentType "application/json" `
        -Body (@{ identifier = $email; password = $pass } | ConvertTo-Json)
    $token = $login.data.accessToken
    Write-Host "[1] login ok"
}
$h = @{ Authorization = "Bearer $token" }

# 2. 开播 → 拿 streamKey/rtmpUrl/playUrl
$live = Invoke-RestMethod -Uri "$base/live" -Method Post -Headers $h -ContentType "application/json" `
    -Body (@{ title = "E2E 直播测试" } | ConvertTo-Json)
$room = $live.data
Write-Host "[2] live created: id=$($room.id) streaming=$($room.streaming)"
Write-Host "    rtmpUrl=$($room.rtmpUrl)"
Write-Host "    playUrl=$($room.playUrl)"
$streamKey = $room.streamKey
$liveId = $room.id

# 3. ffmpeg 循环推流(后台,30s 后停止)
$push = Start-Process -FilePath "ffmpeg" `
    -ArgumentList @("-re", "-stream_loop", "-1", "-i", $video, "-c", "copy", "-f", "flv", "rtmp://127.0.0.1:1935/live/$streamKey") `
    -PassThru -WindowStyle Hidden -RedirectStandardError "E:\ppx\server\ffmpeg-push.log"
Write-Host "[3] ffmpeg pushing pid=$($push.Id)"
Start-Sleep -Seconds 5

# 4. SRS 流列表应出现该流
$srs = Invoke-RestMethod -Uri "http://127.0.0.1:1985/api/v1/streams/?count=10"
$names = @($srs.streams) | ForEach-Object { $_.stream }
Write-Host "[4] srs streams($(@($srs.streams).Count)): $($names -join ', ')"

# 5. 服务端 streaming 标记(refresh=1 不计在线数)
$detail = Invoke-RestMethod -Uri "$base/live/$liveId`?refresh=1" -Headers $h
Write-Host "[5] detail: streaming=$($detail.data.live.streaming) viewers=$($detail.data.viewers)"
if (-not $detail.data.live.streaming) { Write-Host "FAIL: streaming still false"; exit 1 }

# 6. FLV 拉流地址可访问(读前 4 字节,应为 FLV 头 46 4C 56 01 = 'FLV' + 版本)
$flvUrl = $room.playUrl.Replace(".m3u8", ".flv")
$httpClient = New-Object System.Net.Http.HttpClient
$flvResp = $httpClient.GetAsync($flvUrl, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).Result
$buf = New-Object byte[] 4
$stream = $flvResp.Content.ReadAsStreamAsync().Result
$null = $stream.Read($buf, 0, 4)
$head = $buf | ForEach-Object { "{0:X2}" -f $_ }
Write-Host "[6] flv head bytes: $($head -join ' ') (expect 46 4C 56 01 = 'FLV'+ver)"
$stream.Close(); $flvResp.Dispose(); $httpClient.Dispose()

# 7. HLS m3u8 可访问(SRS 对 m3u8 可能返回字节数组,需先解码)
$hlsOk = $false
for ($i = 0; $i -lt 10; $i++) {
    try {
        $hls = Invoke-WebRequest -Uri $room.playUrl -TimeoutSec 10
        $content = $hls.Content
        if ($content -is [byte[]]) { $content = [System.Text.Encoding]::UTF8.GetString($content) }
        $firstLine = ($content -split "`r?`n")[0].Trim()
        Write-Host "[7] hls status=$($hls.StatusCode) first line=$firstLine"
        if ($firstLine.Contains("EXTM3U")) { $hlsOk = $true }
        break
    } catch {
        Start-Sleep -Seconds 3
    }
}
if (-not $hlsOk) { Write-Host "FAIL: hls not available"; exit 1 }

# 8. 清理:停推流 + 下播
Stop-Process -Id $push.Id -Force -ErrorAction SilentlyContinue
Invoke-RestMethod -Uri "$base/live/$liveId/end" -Method Post -Headers $h | Out-Null
Write-Host "[8] push stopped, live ended"
Write-Host "E2E LIVE PASS"