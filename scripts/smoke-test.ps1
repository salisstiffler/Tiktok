# Ripple 阶段 1 API 冒烟测试
# 用法: pwsh scripts/smoke-test.ps1 [-Base http://localhost:18080]
param([string]$Base = "http://localhost:18080")
$ErrorActionPreference = "Stop"
$script:pass = 0; $script:fail = 0

function Check([string]$name, [bool]$cond, [string]$detail = "") {
    if ($cond) { $script:pass++; Write-Host "PASS  $name" -ForegroundColor Green }
    else { $script:fail++; Write-Host "FAIL  $name  $detail" -ForegroundColor Red }
}
function ApiPost([string]$path, [object]$body, [string]$token = $null) {
    $headers = @{}; if ($token) { $headers["Authorization"] = "Bearer $token" }
    Invoke-RestMethod -Uri "$Base$path" -Method Post -ContentType "application/json; charset=utf-8" `
        -Body ([System.Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json))) -Headers $headers
}
function ApiGet([string]$path, [string]$token = $null) {
    $headers = @{}; if ($token) { $headers["Authorization"] = "Bearer $token" }
    Invoke-RestMethod -Uri "$Base$path" -Headers $headers
}
function ApiDelete([string]$path, [string]$token = $null) {
    $headers = @{}; if ($token) { $headers["Authorization"] = "Bearer $token" }
    Invoke-RestMethod -Uri "$Base$path" -Method Delete -Headers $headers
}

Write-Host "=== Ripple smoke test -> $Base ===" -ForegroundColor Cyan

# 1. 健康检查
$r = ApiGet "/health"
Check "health" ($r.code -eq 0 -and $r.data.status -eq "ok") "resp=$($r | ConvertTo-Json -Compress)"

# 2. 发送验证码(万能码 000000,阶段 1 不真发短信)
$r = ApiPost "/api/v1/auth/sms/send" @{ phone = "+8613900001111" }
Check "sms/send" ($r.code -eq 0 -and $r.data.sent -eq $true) "resp=$($r | ConvertTo-Json -Compress)"

# 3. 验证码登录(新用户自动注册)
$r = ApiPost "/api/v1/auth/sms/login" @{ phone = "+8613900001111"; code = "000000" }
Check "sms/login(000000)" ($r.code -eq 0 -and $r.data.accessToken -and $r.data.refreshToken) "resp=$($r | ConvertTo-Json -Compress)"
$access = $r.data.accessToken; $refresh = $r.data.refreshToken

# 4. 错误验证码被拒
$rejected = $false
try { $r = ApiPost "/api/v1/auth/sms/login" @{ phone = "+8613900002222"; code = "111111" }; $rejected = ($r.code -ne 0) }
catch { $rejected = $true }
Check "sms/login 错误码被拒" $rejected ""

# 5. 未带 token 访问受保护路由 -> 401/1002
$unauth = $false
try { ApiGet "/api/v1/users/me" } catch { $unauth = $true }
Check "users/me 无 token 被拒" $unauth ""

# 6. 当前用户资料
$r = ApiGet "/api/v1/users/me" $access
Check "users/me" ($r.code -eq 0 -and $r.data.id -and $r.data.nickname) "resp=$($r | ConvertTo-Json -Compress)"
$myId = $r.data.id

# 7. 推荐流(种子数据 5 条)
$r = ApiGet "/api/v1/feed/for-you?limit=10" $access
Check "feed/for-you(>=5 条)" ($r.code -eq 0 -and @($r.data.items).Count -ge 5) "items=$(@($r.data.items).Count)"
$video = @($r.data.items)[0]
$videoId = $video.id
Write-Host "      first video: id=$videoId author=$($video.author.username) desc='$($video.description)'"

# 8. 关注流(alice 关注了 bob;当前用户关注 bob 后应见 bob 的视频)
$r = ApiPost "/api/v1/users/$($video.author.id)/follow" @{} $access
Check "follow" ($r.code -eq 0) "resp=$($r | ConvertTo-Json -Compress)"
$r = ApiGet "/api/v1/feed/following?limit=10" $access
Check "feed/following(>=1 条)" ($r.code -eq 0 -and @($r.data.items).Count -ge 1) "items=$(@($r.data.items).Count)"

# 9. 点赞 / 取消点赞
$r = ApiPost "/api/v1/videos/$videoId/like" @{} $access
$likeAfter = $r.data.likeCount
Check "like video" ($r.code -eq 0 -and $likeAfter -ge 1) "likeCount=$likeAfter"
$r = ApiDelete "/api/v1/videos/$videoId/like" $access
Check "unlike video" ($r.code -eq 0 -and $r.data.likeCount -eq $likeAfter - 1) "likeCount=$($r.data.likeCount)"

# 10. 收藏 / 取消收藏
$r = ApiPost "/api/v1/videos/$videoId/favorite" @{} $access
Check "favorite" ($r.code -eq 0 -and $r.data.favoriteCount -ge 1) "favoriteCount=$($r.data.favoriteCount)"
$r = ApiDelete "/api/v1/videos/$videoId/favorite" $access
Check "unfavorite" ($r.code -eq 0) ""

# 11. 评论:创建 -> 列表 -> 点赞 -> 删除
$r = ApiPost "/api/v1/videos/$videoId/comments" @{ content = "smoke 测试评论" } $access
$commentId = $r.data.id
Check "create comment" ($r.code -eq 0 -and $commentId) "resp=$($r | ConvertTo-Json -Compress)"
$r = ApiGet "/api/v1/videos/$videoId/comments" $access
Check "list comments(>=1)" ($r.code -eq 0 -and @($r.data.items).Count -ge 1) "items=$(@($r.data.items).Count)"
$r = ApiPost "/api/v1/comments/$commentId/like" @{} $access
Check "like comment" ($r.code -eq 0 -and $r.data.likeCount -ge 1) ""
$r = ApiDelete "/api/v1/comments/$commentId" $access
Check "delete comment" ($r.code -eq 0) ""

# 12. 视频详情 + 状态(status 仅作者可见:访问他人视频应 403/1003;作者视角在阶段 2 上传后覆盖)
$r = ApiGet "/api/v1/videos/$videoId" $access
Check "video detail" ($r.code -eq 0 -and $r.data.id -eq $videoId) ""
$forbidden = $false
try { ApiGet "/api/v1/videos/$videoId/status" $access } catch { $forbidden = $true }
Check "video status 他人视频被拒(仅作者可见)" $forbidden ""

# 13. token 刷新 + 旧 refresh 失效(轮换)
$r = ApiPost "/api/v1/auth/refresh" @{ refreshToken = $refresh }
Check "refresh token" ($r.code -eq 0 -and $r.data.accessToken -and $r.data.refreshToken) ""
$newAccess = $r.data.accessToken; $newRefresh = $r.data.refreshToken
$oldDead = $false
try { $r2 = ApiPost "/api/v1/auth/refresh" @{ refreshToken = $refresh }; $oldDead = ($r2.code -ne 0) }
catch { $oldDead = $true }
Check "旧 refresh 已失效(轮换生效)" $oldDead ""

# 14. 新 access 可用 + 登出
$r = ApiGet "/api/v1/users/me" $newAccess
Check "new access works" ($r.code -eq 0) ""
$r = ApiPost "/api/v1/auth/logout" @{ refreshToken = $newRefresh } $newAccess
Check "logout" ($r.code -eq 0) ""

# 15. 占位路由返回 501(阶段 4-7)
$ph = $false
try { ApiGet "/api/v1/search/videos?q=x" $newAccess } catch { $ph = $true }
Check "search 占位(501/NotImplemented)" $ph ""

Write-Host ""
Write-Host "=== 结果: PASS=$script:pass FAIL=$script:fail ===" -ForegroundColor $(if ($script:fail -eq 0) { "Green" } else { "Red" })
exit $(if ($script:fail -eq 0) { 0 } else { 1 })