# 用户拉黑 E2E(阶段 7b;7c 方向展示):
# 1) 注册 A/B/C 三用户 2) B 上传视频至 published
# 3) A 拉黑 B(幂等) 4) 主页互相标记 isBlocked + 方向字段 blockedByMe/blockedMe
# 5) 拉黑列表双向:me/blocks 与 me/blocked-me 6) feed/搜索/视频详情/他人主页 videos 全部过滤 B
# 7) 未拉黑的 C 不受影响 8) 私信:开新会话 403、发消息 403(双向)
# 9) 解除拉黑后全部恢复(含方向字段与 blocked-me 列表清空)
$ErrorActionPreference = "Stop"
$base = "http://127.0.0.1:18080/api/v1"
$video = "E:\ppx\server\test-clip.mp4"

function Register-User([string]$tag) {
    $email = "blk-$tag-$((Get-Random))@ripple.dev"; $pass = "Test1234!"
    try {
        $reg = Invoke-RestMethod -Uri "$base/auth/register" -Method Post -ContentType "application/json" `
            -Body (@{ email = $email; password = $pass } | ConvertTo-Json)
        return $reg.data.accessToken
    } catch { Write-Host "register failed: $_"; exit 1 }
}

function Expect-HttpError([string]$method, [string]$uri, [string]$token, $body) {
    try {
        if ($body) {
            Invoke-RestMethod -Uri $uri -Method $method -Headers @{ Authorization = "Bearer $token" } `
                -ContentType "application/json" -Body ($body | ConvertTo-Json) | Out-Null
        } else {
            Invoke-RestMethod -Uri $uri -Method $method -Headers @{ Authorization = "Bearer $token" } | Out-Null
        }
        Write-Host "FAIL: expected error from $method $uri"; exit 1
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if (-not $code) { Write-Host "FAIL: no HTTP status: $_"; exit 1 }
        return $code
    }
}

# ---- 1. 三用户 ----
$aToken = Register-User "alice"; $bToken = Register-User "bob"; $cToken = Register-User "carol"
$aMe = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $aToken" }
$bMe = Invoke-RestMethod -Uri "$base/users/me" -Headers @{ Authorization = "Bearer $bToken" }
$bId = $bMe.data.id; $aId = $aMe.data.id
Write-Host "[1] users registered (A=$aId, B=$bId)"

# ---- 2. B 上传视频至 published ----
if (!(Test-Path $video)) {
    ffmpeg -y -loglevel error -f lavfi -i "testsrc=duration=3:size=640x360:rate=30" `
        -f lavfi -i "sine=frequency=440:duration=3" -c:v libx264 -preset veryfast -c:a aac -shortest $video
}
$size = (Get-Item $video).Length
$intent = Invoke-RestMethod -Uri "$base/videos/upload-intent" -Method Post -Headers @{ Authorization = "Bearer $bToken" } `
    -ContentType "application/json" -Body (@{ sizeBytes = $size; contentType = "video/mp4" } | ConvertTo-Json)
$uploadId = $intent.data.uploadId; $uploadUrl = $intent.data.uploadUrl
Invoke-RestMethod -Uri "http://127.0.0.1:18080$uploadUrl" -Method Put -Headers @{ Authorization = "Bearer $bToken" } `
    -InFile $video -ContentType "video/mp4" | Out-Null
$desc = "blk-test-$((Get-Random)) sunset"
$comp = Invoke-RestMethod -Uri "$base/videos/complete" -Method Post -Headers @{ Authorization = "Bearer $bToken" } `
    -ContentType "application/json" -Body (@{ uploadId = $uploadId; description = $desc } | ConvertTo-Json)
$videoId = $comp.data.videoId
$status = ""
for ($i = 0; $i -lt 45; $i++) {
    Start-Sleep -Seconds 2
    $st = Invoke-RestMethod -Uri "$base/videos/$videoId/status" -Headers @{ Authorization = "Bearer $bToken" }
    $status = $st.data.status
    if ($status -in @("published", "failed")) { break }
}
if ($status -ne "published") { Write-Host "FAIL: video not published ($status)"; exit 1 }
Write-Host "[2] B video published: $videoId"

# 拉黑前对照:A 的 for-you 应含该视频;C 始终可见
$pre = Invoke-RestMethod -Uri "$base/feed/for-you?limit=30" -Headers @{ Authorization = "Bearer $aToken" }
if (-not ($pre.data.items | Where-Object { $_.id -eq "$videoId" })) {
    Write-Host "FAIL: video not in A feed before block"; exit 1
}
Write-Host "[3] control: video visible in A feed before block"

# ---- 3. A 建与 B 的会话(拉黑前)----
$conv = Invoke-RestMethod -Uri "$base/conversations" -Method Post -Headers @{ Authorization = "Bearer $aToken" } `
    -ContentType "application/json" -Body (@{ peerId = "$bId" } | ConvertTo-Json)
$convId = $conv.data.id
Write-Host "[4] conversation A-B created before block: $convId"

# ---- 4. A 拉黑 B(幂等)----
$r1 = Invoke-RestMethod -Uri "$base/users/$bId/block" -Method Post -Headers @{ Authorization = "Bearer $aToken" }
if (-not $r1.data.isBlocked) { Write-Host "FAIL: block response"; exit 1 }
$r2 = Invoke-RestMethod -Uri "$base/users/$bId/block" -Method Post -Headers @{ Authorization = "Bearer $aToken" }
if (-not $r2.data.isBlocked) { Write-Host "FAIL: block not idempotent"; exit 1 }
Write-Host "[5] A blocked B (idempotent)"

# ---- 5. 主页互相标记(阶段 7c:含方向字段)----
$pab = Invoke-RestMethod -Uri "$base/users/$bId" -Headers @{ Authorization = "Bearer $aToken" }
$pba = Invoke-RestMethod -Uri "$base/users/$aId" -Headers @{ Authorization = "Bearer $bToken" }
$pbc = Invoke-RestMethod -Uri "$base/users/$bId" -Headers @{ Authorization = "Bearer $cToken" }
if (-not $pab.data.isBlocked) { Write-Host "FAIL: A view of B not blocked"; exit 1 }
if (-not $pba.data.isBlocked) { Write-Host "FAIL: B view of A not blocked (bidirectional mark)"; exit 1 }
if ($pbc.data.isBlocked) { Write-Host "FAIL: C unaffected but marked"; exit 1 }
# 阶段 7c:方向字段 A 视角
if (-not $pab.data.blockedByMe) { Write-Host "FAIL: A view of B: blockedByMe should be true"; exit 1 }
if ($pab.data.blockedMe) { Write-Host "FAIL: A view of B: blockedMe should be false"; exit 1 }
# 阶段 7c:方向字段 B 视角
if ($pba.data.blockedByMe) { Write-Host "FAIL: B view of A: blockedByMe should be false"; exit 1 }
if (-not $pba.data.blockedMe) { Write-Host "FAIL: B view of A: blockedMe should be true"; exit 1 }
Write-Host "[6] profile flags: A-B blocked both ways with direction fields, C unaffected"

# ---- 6. 拉黑列表(阶段 7c:双向)----
$blocks = Invoke-RestMethod -Uri "$base/users/me/blocks?limit=30" -Headers @{ Authorization = "Bearer $aToken" }
if (-not ($blocks.data.items | Where-Object { $_.id -eq "$bId" })) { Write-Host "FAIL: B not in block list"; exit 1 }
$blocksB = Invoke-RestMethod -Uri "$base/users/me/blocks?limit=30" -Headers @{ Authorization = "Bearer $bToken" }
if ($blocksB.data.items.Count -ne 0) { Write-Host "FAIL: B block list should be empty"; exit 1 }
$blockedMeB = Invoke-RestMethod -Uri "$base/users/me/blocked-me?limit=30" -Headers @{ Authorization = "Bearer $bToken" }
if (-not ($blockedMeB.data.items | Where-Object { $_.id -eq "$aId" })) { Write-Host "FAIL: A not in B blocked-me list"; exit 1 }
$blockedMeA = Invoke-RestMethod -Uri "$base/users/me/blocked-me?limit=30" -Headers @{ Authorization = "Bearer $aToken" }
if ($blockedMeA.data.items.Count -ne 0) { Write-Host "FAIL: A blocked-me list should be empty"; exit 1 }
Write-Host "[7] lists: A blocks=[B], B blocked-me=[A], reverse empty"

# ---- 7. 内容过滤 ----
$feed = Invoke-RestMethod -Uri "$base/feed/for-you?limit=30" -Headers @{ Authorization = "Bearer $aToken" }
if ($feed.data.items | Where-Object { $_.id -eq "$videoId" }) { Write-Host "FAIL: blocked video in A feed"; exit 1 }
$feedC = Invoke-RestMethod -Uri "$base/feed/for-you?limit=30" -Headers @{ Authorization = "Bearer $cToken" }
if (-not ($feedC.data.items | Where-Object { $_.id -eq "$videoId" })) { Write-Host "FAIL: C lost video"; exit 1 }
$searchA = Invoke-RestMethod -Uri "$base/search/videos?q=sunset&limit=30" -Headers @{ Authorization = "Bearer $aToken" }
if ($searchA.data.items | Where-Object { $_.id -eq "$videoId" }) { Write-Host "FAIL: blocked video in A search"; exit 1 }
$bUser = $bMe.data.username
$usersA = Invoke-RestMethod -Uri "$base/search/users?q=$bUser" -Headers @{ Authorization = "Bearer $aToken" }
if ($usersA.data | Where-Object { $_.id -eq "$bId" }) { Write-Host "FAIL: blocked user in A user-search"; exit 1 }
$videosA = Invoke-RestMethod -Uri "$base/users/$bId/videos" -Headers @{ Authorization = "Bearer $aToken" }
if ($videosA.data.items.Count -gt 0) { Write-Host "FAIL: blocked user videos visible"; exit 1 }
$code = Expect-HttpError "Get" "$base/videos/$videoId" $aToken $null
if ($code -ne 404) { Write-Host "FAIL: detail of blocked author video should 404, got $code"; exit 1 }
Write-Host "[8] content filtered: feed/search/videos/detail all hidden from A; C unaffected"

# ---- 8. 私信拦截(双向)----
$code1 = Expect-HttpError "Post" "$base/conversations" $aToken @{ peerId = "$bId" }
if ($code1 -ne 403) { Write-Host "FAIL: A open conversation with B should 403, got $code1"; exit 1 }
$code2 = Expect-HttpError "Post" "$base/conversations/$convId/messages" $aToken @{ contentType = "text"; content = "hello blocked" }
if ($code2 -ne 403) { Write-Host "FAIL: A send into old conversation should 403, got $code2"; exit 1 }
$code3 = Expect-HttpError "Post" "$base/conversations/$convId/messages" $bToken @{ contentType = "text"; content = "hello back" }
if ($code3 -ne 403) { Write-Host "FAIL: B send into old conversation should 403 (blocked party), got $code3"; exit 1 }
Write-Host "[9] DM blocked both directions (open=403, send=403)"

# ---- 9. 解除拉黑后恢复(阶段 7c:方向字段与列表同步清空)----
$r = Invoke-RestMethod -Uri "$base/users/$bId/block" -Method Delete -Headers @{ Authorization = "Bearer $aToken" }
if ($r.data.isBlocked) { Write-Host "FAIL: unblock response"; exit 1 }
$feed2 = Invoke-RestMethod -Uri "$base/feed/for-you?limit=30" -Headers @{ Authorization = "Bearer $aToken" }
if (-not ($feed2.data.items | Where-Object { $_.id -eq "$videoId" })) { Write-Host "FAIL: video not restored after unblock"; exit 1 }
$conv2 = Invoke-RestMethod -Uri "$base/conversations" -Method Post -Headers @{ Authorization = "Bearer $aToken" } `
    -ContentType "application/json" -Body (@{ peerId = "$bId" } | ConvertTo-Json)
if ($conv2.data.id -ne "$convId") { Write-Host "FAIL: conversation not reused after unblock"; exit 1 }
$msg = Invoke-RestMethod -Uri "$base/conversations/$convId/messages" -Method Post -Headers @{ Authorization = "Bearer $aToken" } `
    -ContentType "application/json" -Body (@{ contentType = "text"; content = "restored" } | ConvertTo-Json)
if (-not $msg.data.id) { Write-Host "FAIL: send after unblock failed"; exit 1 }
# 阶段 7c:解除后方向字段与 blocked-me 列表清空
$pab2 = Invoke-RestMethod -Uri "$base/users/$bId" -Headers @{ Authorization = "Bearer $aToken" }
if ($pab2.data.isBlocked -or $pab2.data.blockedByMe -or $pab2.data.blockedMe) { Write-Host "FAIL: direction flags not cleared after unblock"; exit 1 }
$blockedMeB2 = Invoke-RestMethod -Uri "$base/users/me/blocked-me?limit=30" -Headers @{ Authorization = "Bearer $bToken" }
if ($blockedMeB2.data.items | Where-Object { $_.id -eq "$aId" }) { Write-Host "FAIL: A still in B blocked-me after unblock"; exit 1 }
Write-Host "[10] unblock: feed restored, conversation reused, send ok, direction flags/lists cleared"

Write-Host "E2E BLOCKS PASS"