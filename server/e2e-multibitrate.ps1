# 多码率转码 E2E(阶段 8c):
# 1) 生成 1280x720 测试片段 2) 注册+上传+完成 3) 轮询转码
# 4) 断言资产含 480p 与 720p 两档(720p 源,1080p 不放大小源)
# 5) 断言两档可下载且分辨率正确(ffprobe)
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"
$video = "E:\ppx\server\test-clip-720p.mp4"

# 1. 生成 5 秒 720p 测试片段
ffmpeg -y -loglevel error -f lavfi -i "testsrc=duration=5:size=1280x720:rate=30" `
    -f lavfi -i "sine=frequency=440:duration=5" -c:v libx264 -preset veryfast -c:a aac -shortest $video
$size = (Get-Item $video).Length
Write-Host "[1] 720p test clip ready: $size bytes"

# 2. 注册 + 上传
$email = "mb-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
$reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
    -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
$token = $reg.data.accessToken
$h = @{ Authorization = "Bearer $token" }

$intent = Invoke-RestMethod -Uri "$base/videos/upload-intent" -Method Post -Headers $h -ContentType "application/json" `
    -Body (@{ sizeBytes = $size; contentType = "video/mp4" } | ConvertTo-Json)
Invoke-RestMethod -Uri "http://127.0.0.1:18080$($intent.data.uploadUrl)" -Method Put -Headers $h -InFile $video -ContentType "video/mp4" | Out-Null
$comp = Invoke-RestMethod -Uri "$base/videos/complete" -Method Post -Headers $h -ContentType "application/json" `
    -Body (@{ uploadId = $intent.data.uploadId; description = "multibitrate e2e" } | ConvertTo-Json)
$videoId = $comp.data.videoId
Write-Host "[2] uploaded videoId=$videoId"

# 3. 轮询转码(最长 120s,多档转码更久)
$status = ""
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Seconds 2
    $st = Invoke-RestMethod -Uri "$base/videos/$videoId/status" -Headers $h
    $status = $st.data.status
    if ($status -in @("published", "failed")) { break }
}
if ($status -ne "published") { Write-Host "FAIL: not published (status=$status)"; exit 1 }
Write-Host "[3] published"

# 4. 断言资产档位
$detail = Invoke-RestMethod -Uri "$base/videos/$videoId" -Headers $h
$variants = @($detail.data.assets | ForEach-Object { $_.variant })
Write-Host "[4] variants: $($variants -join ', ')"
if ($variants -notcontains "720p") { Write-Host "FAIL: missing 720p"; exit 1 }
if ($variants -notcontains "480p") { Write-Host "FAIL: missing 480p"; exit 1 }
if ($variants -contains "1080p") { Write-Host "FAIL: 1080p should not be upscaled from 720p source"; exit 1 }

# 5. 两档下载 + ffprobe 分辨率校验
foreach ($v in @("720p", "480p")) {
    $asset = $detail.data.assets | Where-Object { $_.variant -eq $v }
    $out = "E:\ppx\server\mb-$videoId-$v.mp4"
    Invoke-WebRequest -Uri "http://127.0.0.1:18080$($asset.playlistUrl)" -OutFile $out
    $probe = ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of default=noprint_wrappers=1 $out
    $hVal = ($probe | Select-String "height=(\d+)" | ForEach-Object { $_.Matches[0].Groups[1].Value })
    Write-Host "[5] ${v}: height=$hVal"
    $expected = if ($v -eq "720p") { "720" } else { "480" }
    if ($hVal -ne $expected) { Write-Host "FAIL: ${v} height $hVal != $expected"; exit 1 }
    Remove-Item $out
}
Write-Host "E2E MULTIBITRATE PASS"