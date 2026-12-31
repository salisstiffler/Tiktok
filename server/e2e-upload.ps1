$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"
$video = "E:\ppx\server\test-clip.mp4"

# 0. 生成 5 秒测试视频(640x360 测试图案 + 440Hz 音轨)
if (!(Test-Path $video)) {
    ffmpeg -y -loglevel error -f lavfi -i "testsrc=duration=5:size=640x360:rate=30" `
        -f lavfi -i "sine=frequency=440:duration=5" -c:v libx264 -preset veryfast -c:a aac -shortest $video
}
$size = (Get-Item $video).Length
Write-Host "[0] test clip ready: $size bytes"

# 1. 注册测试用户
$email = "e2e-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
$token = $null
try {
    $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
        -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
    Write-Host "[1] register response: $($reg | ConvertTo-Json -Depth 5 -Compress)"
    $token = $reg.data.accessToken
} catch { Write-Host "[1] register failed: $_" }
if (-not $token) {
    $login = Invoke-RestMethod -Uri "$base/auth/login" -Method Post -ContentType "application/json" `
        -Body (@{ identifier = $email; password = $pass } | ConvertTo-Json)
    $token = $login.data.accessToken
    Write-Host "[1] login ok"
}
$h = @{ Authorization = "Bearer $token" }

# 2. 签发上传会话
$intent = Invoke-RestMethod -Uri "$base/videos/upload-intent" -Method Post -Headers $h -ContentType "application/json" `
    -Body (@{ sizeBytes = $size; contentType = "video/mp4" } | ConvertTo-Json)
Write-Host "[2] intent: $($intent | ConvertTo-Json -Depth 5 -Compress)"
$uploadId = $intent.data.uploadId
$uploadUrl = $intent.data.uploadUrl

# 3. 中转上传(PUT 原始字节)
$put = Invoke-RestMethod -Uri "http://127.0.0.1:18080$uploadUrl" -Method Put -Headers $h -InFile $video -ContentType "video/mp4"
Write-Host "[3] upload: $($put | ConvertTo-Json -Compress)"

# 4. 完成上传
$comp = Invoke-RestMethod -Uri "$base/videos/complete" -Method Post -Headers $h -ContentType "application/json" `
    -Body (@{ uploadId = $uploadId; description = "E2E phase-2 test" } | ConvertTo-Json)
Write-Host "[4] complete: $($comp | ConvertTo-Json -Compress)"
$videoId = $comp.data.videoId

# 5. 轮询转码状态(最长 90s)
$status = ""
for ($i = 0; $i -lt 45; $i++) {
    Start-Sleep -Seconds 2
    $st = Invoke-RestMethod -Uri "$base/videos/$videoId/status" -Headers $h
    $status = $st.data.status
    Write-Host "[5] status: $status"
    if ($status -in @("published", "failed")) { break }
}
if ($status -ne "published") { Write-Host "FAIL: not published"; exit 1 }

# 6. 视频详情(应含 720p asset + 封面)
$detail = Invoke-RestMethod -Uri "$base/videos/$videoId" -Headers $h
Write-Host "[6] detail: $($detail | ConvertTo-Json -Depth 6 -Compress)"

# 7. Range 请求(拖拽场景;资产 URL 从详情动态取,兼容多码率档位命名)
$assetPath = $detail.data.assets[0].playlistUrl
$r = Invoke-WebRequest -Uri "http://127.0.0.1:18080$assetPath" -Headers @{ Range = "bytes=0-1023" } -Method Get
Write-Host "[7] range: status=$($r.StatusCode) content-range=$($r.Headers['Content-Range']) bytes=$($r.RawContentLength)"

# 8. 完整下载 + ffprobe 验证
$out = "E:\ppx\server\downloaded-$videoId.mp4"
Invoke-WebRequest -Uri "http://127.0.0.1:18080$assetPath" -OutFile $out
Write-Host "[8] downloaded: $((Get-Item $out).Length) bytes"
ffprobe -v error -show_entries format=duration -show_entries stream=codec_name,width,height -of default=noprint_wrappers=1 $out

# 9. 封面(如存在)
if ($detail.data.coverUrl) {
    $cover = "E:\ppx\server\downloaded-$videoId-cover.jpg"
    Invoke-WebRequest -Uri "http://127.0.0.1:18080$($detail.data.coverUrl)" -OutFile $cover
    Write-Host "[9] cover downloaded: $((Get-Item $cover).Length) bytes"
}
Write-Host "E2E PASS (videoId=$videoId)"