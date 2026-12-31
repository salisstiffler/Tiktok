# 直播回放 E2E(阶段 8d):
# 1) 注册 2) 开播 3) ffmpeg 推流 ~10s 4) 停推 + 下播
# 5) 轮询 GET /live/{id} 等待 replayUrl 生成(服务端拉流录制→上传 S3→写库)
# 6) 下载回放 ffprobe 校验时长 >= 3s
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"
$video = "E:\ppx\server\test-clip.mp4"
if (!(Test-Path $video)) {
    ffmpeg -y -loglevel error -f lavfi -i "testsrc=duration=5:size=640x360:rate=30" `
        -f lavfi -i "sine=frequency=440:duration=5" -c:v libx264 -preset veryfast -c:a aac -shortest $video
}

# 1. 注册
$email = "replay-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
$reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
    -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
$token = $reg.data.accessToken
$h = @{ Authorization = "Bearer $token" }
Write-Host "[1] registered"

# 2. 开播
$live = Invoke-RestMethod -Uri "$base/live" -Method Post -Headers $h -ContentType "application/json" `
    -Body (@{ title = "replay e2e" } | ConvertTo-Json)
$liveId = $live.data.id
$streamKey = $live.data.streamKey
Write-Host "[2] live created id=$liveId"

# 3. 推流 ~10s(循环 1 次 5s 片段)
$push = Start-Process -FilePath "ffmpeg" `
    -ArgumentList @("-re", "-stream_loop", "1", "-i", $video, "-c", "copy", "-f", "flv", "rtmp://127.0.0.1:1935/live/$streamKey") `
    -PassThru -WindowStyle Hidden -RedirectStandardError "E:\ppx\server\.tmp\ffmpeg-replay-push.log"
Write-Host "[3] pushing pid=$($push.Id)"
Start-Sleep -Seconds 8

# 4. 停推 + 下播
Stop-Process -Id $push.Id -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
Invoke-RestMethod -Uri "$base/live/$liveId/end" -Method Post -Headers $h | Out-Null
Write-Host "[4] push stopped and live ended"

# 5. 轮询等待回放生成(录制器在流断开后上传,最长 60s)
$replayUrl = $null
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Seconds 2
    $detail = Invoke-RestMethod -Uri "$base/live/$liveId" -Headers $h
    $replayUrl = $detail.data.live.replayUrl
    if ($replayUrl) { break }
}
if (-not $replayUrl) { Write-Host "FAIL: replayUrl never appeared"; exit 1 }
Write-Host "[5] replayUrl=$replayUrl"

# 6. 下载 + ffprobe 校验
$out = "E:\ppx\server\.tmp\replay-$liveId.mp4"
Invoke-WebRequest -Uri "http://127.0.0.1:18080$replayUrl" -OutFile $out
$size = (Get-Item $out).Length
$probe = ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $out
$dur = [double]$probe
Write-Host "[6] downloaded $size bytes, duration=$dur s"
if ($size -lt 100000) { Write-Host "FAIL: replay too small"; exit 1 }
if ($dur -lt 3) { Write-Host "FAIL: replay duration $dur < 3s"; exit 1 }
Remove-Item $out
Write-Host "E2E REPLAY PASS"