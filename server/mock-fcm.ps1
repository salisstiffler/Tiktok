# Mock FCM 服务(阶段 8b E2E 用):监听 127.0.0.1:19099
# - POST /token                     → {"access_token":"mock-token","expires_in":3600}
# - POST /v1/projects/*/messages:send → {"name":"projects/e2e/messages/1"}
# 所有请求追加写入 .tmp\fcm-mock.log(供断言)。
$ErrorActionPreference = "Stop"
$logDir = Join-Path $PSScriptRoot ".tmp"
if (!(Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$log = Join-Path $logDir "fcm-mock.log"
"" | Set-Content $log

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://127.0.0.1:19099/")
$listener.Start()
Write-Host "mock-fcm listening on 19099"

while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    $req = $ctx.Request
    $reader = [System.IO.StreamReader]::new($req.InputStream)
    $body = $reader.ReadToEnd()
    Add-Content -Path $log -Value "$($req.Url.AbsolutePath)|$body" -Encoding UTF8
    $respText = if ($req.Url.AbsolutePath -eq "/token") {
        '{"access_token":"mock-token","expires_in":3600}'
    } else {
        '{"name":"projects/e2e/messages/1"}'
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($respText)
    $ctx.Response.ContentType = "application/json"
    $ctx.Response.ContentLength64 = $bytes.Length
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.Close()
}