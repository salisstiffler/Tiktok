# E2E: client APM metrics reporting + admin aggregation (Phase 8 · L166 closure).
# Usage: pwsh -ExecutionPolicy Bypass -File server/e2e-apm-report.ps1 [-Base http://127.0.0.1:18080] [-Key ripple-admin-dev-key]
param(
    [string]$Base = 'http://127.0.0.1:18080',
    [string]$Key  = 'ripple-admin-dev-key'
)

$ErrorActionPreference = 'Stop'
$script:pass = 0
$script:fail = 0
function Check($name, $cond) {
    if ($cond) { $script:pass++; Write-Host "PASS: $name" }
    else       { $script:fail++; Write-Host "FAIL: $name" }
}

function Post-Json($url, $body, $headers) {
    $h = @{'Content-Type'='application/json'}
    if ($headers) { $headers.GetEnumerator() | ForEach-Object { $h[$_.Key] = $_.Value } }
    return Invoke-RestMethod -Uri $url -Method Post -Body ($body | ConvertTo-Json -Depth 6 -Compress) -Headers $h -TimeoutSec 15
}

# 1) health
$health = Invoke-RestMethod -Uri "$Base/health" -TimeoutSec 10
Check 'health code=0' ($health.code -eq 0)

# 2) report WITHOUT token -> 401
$got401 = $false
try {
    Invoke-RestMethod -Uri "$Base/api/v1/metrics/client" -Method Post -ContentType 'application/json' `
        -Body '{"events":[{"type":"first_frame","value":100}]}' -TimeoutSec 10 | Out-Null
} catch {
    $got401 = ($_.Exception.Response.StatusCode.value__ -eq 401)
}
Check 'report without token -> 401' $got401

# 3) register + login a fresh account
$ts   = [DateTimeOffset]::Now.ToUnixTimeSeconds()
$email = "e2e-apm-$ts@ripple.dev"
$reg = Post-Json "$Base/api/v1/auth/register" @{email=$email; password='Test1234!'} $null
Check 'register ok' ($reg.code -eq 0)
$login = Post-Json "$Base/api/v1/auth/login" @{identifier=$email; password='Test1234!'} $null
Check 'login ok' ($login.code -eq 0)
$tok = $login.data.accessToken
$auth = @{Authorization = "Bearer $tok"}

# 4) valid batch: 3 first_frame + 1 cold_start + 1 stall + 1 app_launch + 1 invalid type -> accepted = 6
$batch = @{ events = @(
    @{type='first_frame'; value=111; videoId='1'},
    @{type='first_frame'; value=222; videoId='2'},
    @{type='first_frame'; value=333; videoId='3'},
    @{type='cold_start';  value=1500},
    @{type='stall';       value=45;  videoId='4'},
    @{type='app_launch';  value=800},
    @{type='bogus_type';  value=42}
) }
$r = Post-Json "$Base/api/v1/metrics/client" $batch $auth
Check 'batch accepted=6 (invalid type skipped)' ($r.code -eq 0 -and $r.data.accepted -eq 6)

# 5) empty batch -> 400
$got400 = $false
try { Post-Json "$Base/api/v1/metrics/client" @{events=@()} $auth | Out-Null }
catch { $got400 = ($_.Exception.Response.StatusCode.value__ -eq 400) }
Check 'empty batch -> 400' $got400

# 6) oversize batch (51) -> 400
$big = @{ events = @(1..51 | ForEach-Object { @{type='first_frame'; value=100} }) }
$got400b = $false
try { Post-Json "$Base/api/v1/metrics/client" $big $auth | Out-Null }
catch { $got400b = ($_.Exception.Response.StatusCode.value__ -eq 400) }
Check 'oversize batch(51) -> 400' $got400b

# 7) out-of-range value -> accepted=0
$bad = @{ events = @(@{type='first_frame'; value=999999999}) }
$r2 = Post-Json "$Base/api/v1/metrics/client" $bad $auth
Check 'out-of-range value -> accepted=0' ($r2.code -eq 0 -and $r2.data.accepted -eq 0)

# 8) admin metrics shows clientPerformance with aggregated quantiles
Start-Sleep -Milliseconds 300
$m = Invoke-RestMethod -Uri "$Base/api/v1/admin/metrics" -Headers @{'X-Admin-Key'=$Key} -TimeoutSec 15
$ff = $m.data.clientPerformance.first_frame
$cs = $m.data.clientPerformance.cold_start
$st = $m.data.clientPerformance.stall
$al = $m.data.clientPerformance.app_launch
Check 'clientPerformance.first_frame present' ($null -ne $ff)
Check 'first_frame count >= 3' ($ff.count -ge 3)
Check 'first_frame min <= 111'  ($ff.min -le 111)
Check 'first_frame max >= 333'  ($ff.max -ge 333)
Check 'first_frame p50 in range' ($ff.p50 -ge $ff.min -and $ff.p50 -le $ff.max)
Check 'first_frame p95 >= p50'  ($ff.p95 -ge $ff.p50)
Check 'cold_start present count>=1' ($null -ne $cs -and $cs.count -ge 1)
Check 'stall present count>=1'      ($null -ne $st -and $st.count -ge 1)
Check 'app_launch present count>=1' ($null -ne $al -and $al.count -ge 1)
Check 'bogus_type not stored' ($null -eq $m.data.clientPerformance.bogus_type)

Write-Host "`n== e2e-apm-report: $script:pass passed, $script:fail failed =="
if ($script:fail -gt 0) { exit 1 } else { exit 0 }