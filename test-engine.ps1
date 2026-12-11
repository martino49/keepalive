# test-engine.ps1 - dry-run harness for KeepAliveEngine.ps1 (no side effects).
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'KeepAliveEngine.ps1')

$pass = 0; $fail = 0
function Check($name, $cond) {
    if ($cond) { Write-Host "  ok - $name"; $script:pass++ }
    else { Write-Host "  FAIL - $name"; $script:fail++ }
}

Write-Host '== engine primitives =='
$idle = Get-KAIdleSeconds
Check 'Get-KAIdleSeconds returns a number' ($idle -is [double] -and $idle -ge 0)
$fg = Get-KAForegroundProcess
Check "Get-KAForegroundProcess returns string (got '$fg')" ($fg -is [string])
Check 'Test-KAFullscreen returns bool' ((Test-KAFullscreen) -is [bool])

Write-Host '== suppression rules =='
$cfgIdle = @{ IdleThreshold = 99999; Blacklist = @(); RespectFullscreen = $false }
$r1 = Get-KASuppressionReason $cfgIdle
Check 'idle threshold suppresses' ($r1 -like 'user active*')

if ($fg) {
    $cfgBlack = @{ IdleThreshold = 0; Blacklist = @("*$fg*", 'NOSUCHPROC'); RespectFullscreen = $false }
    $r2 = Get-KASuppressionReason $cfgBlack
    Check "blacklist suppresses foreground app ($fg)" ($r2 -like "*no-tap list*")
} else {
    Write-Host "  skip - blacklist check (no foreground process in this session)"
}

$cfgFree = @{ IdleThreshold = 0; Blacklist = @(); RespectFullscreen = $false }
Check 'no rules = no suppression' ((Get-KASuppressionReason $cfgFree) -eq '')

Write-Host '== cycle + dry-run =='
$st = Initialize-KAEngine -Key 'Shift' -Interval 1 -ActiveMinutes 0.016 -RestMinutes 0.05 -InputMode 'key' -PowerRequest -DryRun
Start-KACycle $st
Check 'starts in ACTIVE' ($st.Phase -eq 'ACTIVE')

$sawPress = $false
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 300
    $out = Invoke-KATick $st
    if ($out.Events -match 'dry-run: would press Shift') { $sawPress = $true }
    if ($st.Phase -eq 'REST') { break }
}
Check 'dry-run presses log without executing' $sawPress
Check 'cycle enters REST' ($st.Phase -eq 'REST')

$pressesInRest = $st.PressCount
Start-Sleep -Milliseconds 500
[void](Invoke-KATick $st)
Check 'REST performs no input' ($st.PressCount -eq $pressesInRest)

$sawActive = $false
for ($i = 0; $i -lt 40 -and $st.Phase -eq 'REST'; $i++) {
    Start-Sleep -Milliseconds 300
    $out = Invoke-KATick $st
    if ($out.Events -match 'ACTIVE started') { $sawActive = $true }
}
Check 'cycle returns to ACTIVE' ($sawActive -or $st.Phase -eq 'ACTIVE')

Write-Host '== never-rest mode =='
$st2 = Initialize-KAEngine -Interval 1 -ActiveMinutes 0 -RestMinutes 2 -InputMode 'none' -PowerRequest -DryRun
Check 'never rest recognized' $st2.NeverRest
Start-KACycle $st2
$st2.PhaseEnd = (Get-Date).AddSeconds(-1)
[void](Invoke-KATick $st2)
Check 'never-rest stays ACTIVE after window' ($st2.Phase -eq 'ACTIVE')

Write-Host '== mouse mode =='
$st3 = Initialize-KAEngine -Interval 1 -ActiveMinutes 0.5 -InputMode 'mouse' -PowerRequest -DryRun
Start-KACycle $st3
$out3 = Invoke-KATick $st3
Check 'mouse dry-run logged' ($out3.Events -match 'dry-run: would nudge mouse')

Write-Host '== single instance =='
# The single-instance mutex is session-scoped: if the KeepAlive app (or a
# leftover shell that dot-sourced the engine) holds it, the "not already
# running" pre-condition cannot hold. Detect that and report it as a skip
# instead of a FAIL, then still prove the detection path works.
$foreignHolder = (Test-KAAlreadyRunning) -eq $true
if ($foreignHolder) {
    # The single-instance mutex is session-scoped: the KeepAlive app (or a
    # leftover shell that dot-sourced the engine) may legitimately hold it.
    Write-Host '  skip - another instance holds the mutex in this session (expected when the app runs)'
} else {
    Check 'not already running at start' ($true)
    $m = New-KAMutex
    Check 'mutex detects the running instance' ((Test-KAAlreadyRunning) -eq $true)
    # Dispose() alone never releases an owned named mutex; this is the regression
    # guard for the Release-KAMutex fix.
    Release-KAMutex
    Check 'mutex released after Release-KAMutex' ((Test-KAAlreadyRunning) -eq $false)
}

Write-Host '== tier 2: schedule window =='
$sched = Test-KAInSchedule -From '00:00' -Until '23:59' -Days @() -Now (Get-Date)
Check 'all-day window always in' ($sched.InWindow)
$sched2 = Test-KAInSchedule -From '00:00' -Until '00:01' -Days @() -Now (Get-Date)
if ($sched2.InWindow) {
    Write-Host '  skip - currently inside the 00:00-00:01 window'
} else {
    Check 'narrow window excludes now' (-not $sched2.InWindow)
    Check 'next start computed' ($sched2.NextStart -is [DateTime])
}
# overnight window (22:00-06:00) must be handled both halves
$midnight = [DateTime]::new(2026, 11, 2, 23, 30, 0)
$sched3 = Test-KAInSchedule -From '22:00' -Until '06:00' -Days @() -Now $midnight
Check 'overnight window in (23:30)' $sched3.InWindow
$morning = [DateTime]::new(2026, 11, 2, 3, 0, 0)
$sched4 = Test-KAInSchedule -From '22:00' -Until '06:00' -Days @() -Now $morning
Check 'overnight window in (03:00)' $sched4.InWindow
$noon = [DateTime]::new(2026, 11, 3, 12, 0, 0)
$sched5 = Test-KAInSchedule -From '22:00' -Until '06:00' -Days @() -Now $noon
Check 'overnight window out (12:00)' (-not $sched5.InWindow)
# day filter
$sched6 = Test-KAInSchedule -From '00:00' -Until '23:59' -Days @('Sunday') -Now $noon
if ($noon.DayOfWeek -eq 'Sunday') {
    Check 'day filter includes Sunday' $sched6.InWindow
} else {
    Check 'day filter excludes other days' (-not $sched6.InWindow)
}

Write-Host '== tier 2: run until / run for =='
$st4 = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'power' -PowerRequest -RunFor '30m'
Check 'run-for parsed to a stop time' ($st4.StopAt -is [DateTime])
$st5 = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'power' -PowerRequest -RunUntil '23:59'
Check 'run-until parsed to a stop time' ($st5.StopAt -is [DateTime])
$st6 = Initialize-KAEngine -InputMode 'power' -PowerRequest -RunFor '1h30m'
$mins = ($st6.StopAt - (Get-Date)).TotalMinutes
Check '1h30m parsed to 90 minutes' ($mins -gt 89 -and $mins -lt 91)
$st7 = Initialize-KAEngine -InputMode 'power' -PowerRequest -RunFor 'bogus'
Check 'unparsable duration = no stop time' ($null -eq $st7.StopAt)
# stop-at fires inside the tick
$st8 = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'none' -PowerRequest -RunFor '0m'
if (-not $st8.StopAt) { $st8.StopAt = (Get-Date).AddSeconds(-1) }
Start-KACycle $st8
$out8 = Invoke-KATick $st8
Check 'expired run window stops the engine' ($st8.Phase -eq 'STOPPED' -and $out8.Events -match 'Run window ended')

Write-Host '== tier 2: battery =='
Check 'ignore mode always allows' (Test-KABatteryAllows 'ignore' 'battery')
Check 'require-ac blocks battery' (-not (Test-KABatteryAllows 'require-ac' 'battery'))
Check 'require-ac allows ac' (Test-KABatteryAllows 'require-ac' 'ac')
Check 'unknown power source allows' (Test-KABatteryAllows 'require-ac' 'unknown')
$src = Get-KAPowerSource
Check "power source query works (got '$src')" (@('ac', 'battery', 'unknown').Contains($src))
$st9 = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'key' -BatteryMode 'require-ac'
if ($src -eq 'battery') {
    Check 'battery suppression reason present' ((Get-KASuppressionReason $st9.Cfg) -like 'on battery*')
} else {
    Check 'ac = no suppression' ((Get-KASuppressionReason $st9.Cfg) -eq '')
}

Write-Host '== tier 2: day list + duration parsing =='
Check 'day list splits' ((Split-KADayList @('mon, tue', 'wed')).Count -eq 3)
Check 'days trimmed' ((Split-KADayList @(' mon ') | ForEach-Object { $_ }) -eq 'mon')
Check 'duration split' ((Split-KADayList @()).Count -eq 0)

Write-Host '== tier 4: deadline, summary, resume, diagnose =='
# deadline warning fires once, five minutes out, and names the time left
$stD = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'none' -PowerRequest -DryRun
Start-KACycle $stD
$stD.StopAt = (Get-Date).AddSeconds(200)
$outD = Invoke-KATick $stD
Check 'deadline warning fires' (($outD.Events -join '|') -like '*Run window ends in*')
Check 'deadline warning remembered' ($stD.WarnedDeadline)
$outD2 = Invoke-KATick $stD
Check 'deadline warning fires once only' (($outD2.Events -join '|') -notlike '*Run window ends in*')
# and the run-end path adds the completion summary
$stD.StopAt = (Get-Date).AddSeconds(-1)
$outD3 = Invoke-KATick $stD
Check 'completed run is summarised' (($outD3.Events -join '|') -like '*Run complete*')
Check 'summary counts actions' (($outD3.Events -join '|') -like "*$($stD.PressCount) actions*")
$summary = Get-KARunSummary $stD
Check 'summary text shape' ($summary -like 'Run complete: * awake, * actions, * rests')

# rest counting increments once per REST phase
$stR = Initialize-KAEngine -Interval 1 -ActiveMinutes 0.016 -RestMinutes 0.05 -InputMode 'none' -PowerRequest -DryRun
Start-KACycle $stR
for ($i = 0; $i -lt 40 -and $stR.Phase -ne 'REST'; $i++) {
    Start-Sleep -Milliseconds 300
    [void](Invoke-KATick $stR)
}
Check 'a REST phase was counted' ($stR.Rests -ge 1)
Check 'Rest count is a number' ($stR.Rests -is [int])

# resume recovery (dry-run: no real power request is touched)
$stW2 = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'power' -PowerRequest -DryRun
Start-KACycle $stW2
$r = Resume-KAAfterWake $stW2
Check 'resume re-claims (dry-run)' (($r.Events -join '|') -like '*dry-run: would re-claim power request after resume*')
Check 'resume reports re-claimed' ($r.Resumed -eq $true)
$stW3 = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'key'
Start-KACycle $stW3
$r3 = Resume-KAAfterWake $stW3
Check 'resume without power request is quiet' (($r3.Events -join '|') -eq 'resumed from sleep')
Check 'resume reports no re-claim' ($r3.Resumed -eq $false)

# diagnostics: shape of the report, with and without a live state
$diag = Get-KAPowerDiagnostics -State $null
Check 'diagnostics header' ($diag[0] -like 'KeepAlive power diagnostics*')
Check 'diagnostics has power source' (($diag -join '|') -like '*Power source now: *')
Check 'diagnostics has sleep timeouts' (($diag -join '|') -like '*Sleep after (on AC): *')
Check 'diagnostics has requests dump' (($diag -join '|') -like '*Power requests*')
$diag2 = Get-KAPowerDiagnostics -State $stW2
Check 'diagnostics sees a live claim' (($diag2 -join '|') -like '*holding a power request since*')

Write-Host '== tier 3: process triggers =='
Check 'process list splits' ((Split-KAProcessList @('node, chrome', 'excel')).Count -eq 3)
Check 'process list trims' ((Split-KAProcessList @(' node ') | ForEach-Object { $_ }) -eq 'node')
Check 'process match exact' ((Find-KAProcessMatch -Names @('node') -Running @('chrome', 'node')) -eq 'node')
Check 'process match wildcard' ((Find-KAProcessMatch -Names @('vis*') -Running @('VisualStudio')) -eq 'VisualStudio')
Check 'process match miss is null' ($null -eq (Find-KAProcessMatch -Names @('node') -Running @('chrome')))
Check 'empty names never match' ($null -eq (Find-KAProcessMatch -Names @('') -Running @('node')))
Check 'empty list never runs' ((Test-KAProcessRunning @()) -eq $false)
Check 'detects this very session' (Test-KAProcessRunning @('pwsh*', 'powershell*'))

# -WhileProcess: gate the run on a live process (ping lives ~24s, we kill it early)
$probe = Start-Process -FilePath 'ping' -ArgumentList '127.0.0.1', '-n', '25' -WindowStyle Hidden -PassThru
$stW = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'none' -PowerRequest -DryRun -WhileProcess 'ping'
Check 'while-trigger parsed into config' (@($stW.Cfg.WhileProcess) -eq 'ping')
Start-KACycle $stW
Start-Sleep -Milliseconds 400
[void](Invoke-KATick $stW)
Check 'acts while the trigger process runs' ($stW.Phase -eq 'ACTIVE')
Stop-Process -Id $probe.Id -Force
Start-Sleep -Milliseconds 400
$outW = Invoke-KATick $stW
Check 'waits when the trigger process exits' ($stW.Phase -eq 'WAITING')
Check 'waiting is reported' (($outW.Events -join '|') -like '*waiting for process*')

# -UntilProcessGone: watchers gone = the run is over
$stU = Initialize-KAEngine -Interval 1 -ActiveMinutes 1 -RestMinutes 1 -InputMode 'none' -PowerRequest -DryRun -UntilProcessGone 'ping'
Check 'until-gone parsed into config' (@($stU.Cfg.UntilProcessGone) -eq 'ping')
Start-KACycle $stU
$outU = Invoke-KATick $stU
Check 'stops when the watched process is gone' ($stU.Phase -eq 'STOPPED')
Check 'stop reports Ended' ($outU.Ended -eq $true)
Check 'stop names the process' (($outU.Events -join '|') -like '*watched process(es) gone (ping)*')

Write-Host '== tier 5: sleep timeout vs REST window =='
Check 'equal timeout is safe' (Test-KARestWindowSafe -RestMinutes 4 -TimeoutMinutes 4)
Check 'longer timeout is safe' (Test-KARestWindowSafe -RestMinutes 4 -TimeoutMinutes 10)
Check 'shorter timeout is not safe' (-not (Test-KARestWindowSafe -RestMinutes 4 -TimeoutMinutes 3))
Check 'never-sleep timeout is safe' (Test-KARestWindowSafe -RestMinutes 4 -TimeoutMinutes 0)
Check 'unknown timeout does not nag' (Test-KARestWindowSafe -RestMinutes 4 -TimeoutMinutes $null)
Check 'never-rest needs no window' (Test-KARestWindowSafe -RestMinutes 0 -TimeoutMinutes 1)

$sleepTo = Get-KASleepTimeouts
Check 'sleep timeouts readable or null' (($null -eq $sleepTo.AcMinutes -and $null -eq $sleepTo.DcMinutes) -or (($null -ne $sleepTo.AcMinutes -and $sleepTo.AcMinutes -ge 0) -and ($null -ne $sleepTo.DcMinutes -and $sleepTo.DcMinutes -ge 0)))

$srcNow = Get-KAPowerSource
$warnLines = Get-KASleepTimeoutWarning @{ ActiveMinutes = 60; RestMinutes = 999 }
$warnText = ($warnLines -join '|')
if ($srcNow -eq 'ac') {
    Check 'long REST warns on AC' ($warnText -like '*on AC*')
    Check 'warning names the AC fix' ($warnText -like '*powercfg /change standby-timeout-ac*')
} elseif ($srcNow -eq 'battery') {
    Check 'long REST warns on battery' ($warnText -like '*on battery*')
    Check 'warning names the battery fix' ($warnText -like '*powercfg /change standby-timeout-dc*')
} else {
    Check 'unknown source warns on both' ($warnText -like '*on AC*' -and $warnText -like '*on battery*')
}
Check 'never-rest raises no warning' ((Get-KASleepTimeoutWarning @{ ActiveMinutes = 0; RestMinutes = 999 }).Count -eq 0)
Check 'no cfg raises no warning' ((Get-KASleepTimeoutWarning $null).Count -eq 0)

$diag3 = Get-KAPowerDiagnostics -State $null
Check 'diagnose states a verdict' (($diag3 -join '|') -like '*Verdict:*')
Check 'diagnose names the fix when unsafe' (($diag3 -join '|') -like '*powercfg /change standby-timeout-*' -or ($diag3 -join '|') -like '*Verdict: a 4 min REST window is safe*')

Write-Host "RESULT: $pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
exit 0
