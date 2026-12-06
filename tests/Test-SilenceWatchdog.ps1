# Tests for the cyanrip watchdog and auto-resume (2026-12-06): cyanrip prints nothing while
# it sets the disc up, and on a slow drive that took 5m23s (Neil Young Greatest Hits in a
# GP75N). The 5-minute silence limit killed every run before a track started, and each kill
# skipped the next track: tracks 1-6 were skipped without ever being read.
# Run: powershell -NoProfile -File tests\Test-SilenceWatchdog.ps1   (also under pwsh)

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -ceq "$Actual") { $script:Pass++; Write-Host "  PASS $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $Name - expected '$Expected', got '$Actual'" -ForegroundColor Red }
}
function Import-Functions([string]$Path, [string[]]$Names) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $Path), [ref]$null, [ref]$null)
    foreach ($fn in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $Names }, $true)) {
        . ([scriptblock]::Create($fn.Extent.Text))
        Set-Item -Path "function:script:$($fn.Name)" -Value (Get-Item "function:$($fn.Name)").ScriptBlock
    }
}
$rip = Join-Path $PSScriptRoot '..\rip-audio.ps1'
Import-Functions $rip @('Get-NextTrackToRip', 'Get-CyanripResumeDecision')

Write-Host "`nGet-NextTrackToRip (the track named in the timeout message)" -ForegroundColor Cyan
Assert-Equal 'whole-disc run, nothing done: track 1' 1 (Get-NextTrackToRip -CyanripArgs @('-d', 'D:') -LastCompleted 0)
Assert-Equal 'whole-disc run after track 3: track 4' 4 (Get-NextTrackToRip -CyanripArgs @('-d', 'D:') -LastCompleted 3)
Assert-Equal 'resume run -l 7,8,9 with nothing done: track 7, not track 1' 7 (Get-NextTrackToRip -CyanripArgs @('-d', 'D:', '-l', '7,8,9') -LastCompleted 0)
Assert-Equal 'resume run -l 7,8,9 after track 7: track 8' 8 (Get-NextTrackToRip -CyanripArgs @('-l', '7,8,9') -LastCompleted 7)
Assert-Equal 'resume run with a gap -l 2,5,6 after track 2: track 5' 5 (Get-NextTrackToRip -CyanripArgs @('-l', '2,5,6') -LastCompleted 2)

Write-Host "`nGet-CyanripResumeDecision" -ForegroundColor Cyan
$d = Get-CyanripResumeDecision -Requested (1..16) -LastCompleted 0 -RipStarted $false -SetupRetriesLeft 1
Assert-Equal 'killed during setup, retry left: retry' 'retry' $d.Action
Assert-Equal 'killed during setup: nothing skipped' 0 $d.FailedTrack
Assert-Equal 'killed during setup: the same 16 tracks again' '1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16' ($d.Remaining -join ',')
$d = Get-CyanripResumeDecision -Requested (1..16) -LastCompleted 0 -RipStarted $false -SetupRetriesLeft 0
Assert-Equal 'setup failed again: stop, never skip' 'stop' $d.Action
Assert-Equal 'stop names the tracks not ripped' 16 @($d.Remaining).Count
$d = Get-CyanripResumeDecision -Requested (1..8) -LastCompleted 3 -RipStarted $true -SetupRetriesLeft 1
Assert-Equal 'stuck mid-rip after track 3: skip' 'skip' $d.Action
Assert-Equal 'stuck mid-rip after track 3: track 4 skipped' 4 $d.FailedTrack
Assert-Equal 'stuck mid-rip after track 3: 5-8 resumed' '5,6,7,8' ($d.Remaining -join ',')
$d = Get-CyanripResumeDecision -Requested @(7, 8, 9) -LastCompleted 0 -RipStarted $true
Assert-Equal 'resume run stuck on its first track: that track (7) skipped' 7 $d.FailedTrack
$d = Get-CyanripResumeDecision -Requested @(5, 6) -LastCompleted 6 -RipStarted $true
Assert-Equal 'every requested track finished: done' 'done' $d.Action

Write-Host "`nWiring in rip-audio.ps1" -ForegroundColor Cyan
$text = [IO.File]::ReadAllText((Resolve-Path $rip))
Assert-Equal 'setup phase has its own longer limit' $true ($text.Contains('$limit = if ($ripStarted) { $silenceTimeoutMinutes } else { $setupTimeoutMinutes }'))
Assert-Equal 'the timeout names the next requested track, not last+1' $true ($text.Contains('$failedTrack = Get-NextTrackToRip -CyanripArgs $CyanripArgs -LastCompleted $lastCompletedTrack'))
Assert-Equal 'cyanrip is killed in a finally (Ctrl+C leaves no orphan)' $true ($text -match '\} finally \{\s+if \(-not \$proc\.HasExited\) \{\s+try \{ \$proc\.Kill\(\)')
Assert-Equal 'the result says whether a track started' $true ($text.Contains('RipStarted = $ripStarted'))

Write-Host "`nStart-CyanripWithErrorDetection against a fake cyanrip (tiny limits)" -ForegroundColor Cyan
Import-Functions $rip @('Start-CyanripWithErrorDetection', 'New-RipProgress', 'Update-RipProgress', 'Format-RipDuration', 'Get-RipProgressView', 'Show-RipProgress')
function Get-Command { [pscustomobject]@{ Source = (Get-Process -Id $PID).Path } }
function Write-Log { param($m) $script:Logged += "$m" }
function Write-Progress { param($Id, $Activity, $Status, $PercentComplete, $CurrentOperation, [switch]$Completed) }
$album = 'Album'; $driveLetter = 'X:'; $cdioErrorThreshold = 30; $DiscNum = 0; $script:RipStagingRoot = $null
$fakeDir = Join-Path ([IO.Path]::GetTempPath()) "fake-cyanrip-$PID"
New-Item -ItemType Directory -Path $fakeDir -Force | Out-Null
function New-Fake([string]$Name, [string]$Body) { $f = Join-Path $fakeDir $Name; Set-Content -LiteralPath $f -Value $Body -Encoding ASCII; $f }
$silentSetup = New-Fake 'setup.ps1' "Start-Sleep -Seconds 60"
$silentTrack = New-Fake 'track.ps1' "'Disc tracks:    2'; 'Tracks:'; 'Ripping and encoding track 1, progress - 5.00%'; Start-Sleep -Seconds 60"
$psArgs = { param($f) @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $f) }
try {
    $script:Logged = @()
    # setup limit 3 s, silence limit 0.5 s: a silent setup must wait for the setup limit
    $silenceTimeoutMinutes = 0.5 / 60; $setupTimeoutMinutes = 3 / 60
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $res = Start-CyanripWithErrorDetection -CyanripArgs (& $psArgs $silentSetup) -WorkDir $PSScriptRoot 6>$null
    Assert-Equal 'silent setup: killed' $true $res.Killed
    Assert-Equal 'silent setup: no track started' $false $res.RipStarted
    Assert-Equal 'silent setup: the setup limit applied, not the silence limit' $true ($sw.Elapsed.TotalSeconds -ge 2.5)
    Assert-Equal 'silent setup: logged as a setup timeout' $true (@($script:Logged | Where-Object { $_ -like 'Setup timeout*' }).Count -eq 1)

    $script:Logged = @()
    $silenceTimeoutMinutes = 1 / 60; $setupTimeoutMinutes = 30 / 60
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $res = Start-CyanripWithErrorDetection -CyanripArgs ((& $psArgs $silentTrack) + @('-l', '7,8')) -WorkDir $PSScriptRoot 6>$null
    Assert-Equal 'silent mid-track: killed after the silence limit, not the setup limit' $true ($res.Killed -and $sw.Elapsed.TotalSeconds -lt 20)
    Assert-Equal 'silent mid-track: a track had started' $true $res.RipStarted
    Assert-Equal 'silent mid-track: names track 7 (the -l list), not track 1' $true (@($script:Logged | Where-Object { $_ -like '*likely stuck on track 7*' }).Count -eq 1)

    # An interruption (Ctrl+C stops the script the same way an error does): cyanrip must not be left running
    $silenceTimeoutMinutes = 5; $setupTimeoutMinutes = 20
    $before = @(Get-CimInstance Win32_Process -Filter "Name like 'p%sh%.exe'" | Where-Object { $_.CommandLine -like "*$silentTrack*" }).Count
    function Write-Host { param($Object, $ForegroundColor) if ("$Object" -like '*Disc tracks*') { throw 'interrupted' } }
    try { [void](Start-CyanripWithErrorDetection -CyanripArgs (& $psArgs $silentTrack) -WorkDir $PSScriptRoot) } catch { }
    Remove-Item Function:\Write-Host
    Start-Sleep -Milliseconds 500
    $after = @(Get-CimInstance Win32_Process -Filter "Name like 'p%sh%.exe'" | Where-Object { $_.CommandLine -like "*$silentTrack*" }).Count
    Assert-Equal 'interrupted run: cyanrip is killed, not left behind' $before $after
} finally {
    Remove-Item -LiteralPath $fakeDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "`nSkipped tracks are retried once at the end" -ForegroundColor Cyan
Import-Functions $rip @('Invoke-CyanripWithAutoResume', 'Test-CyanripCrashExit', 'Get-RippedTrackNumbers', 'Get-DiscCareHint', 'Write-DiscCareHint')
Assert-Equal 'finished tracks read from cyanrip output' '3,6' ((Get-RippedTrackNumbers -Lines @('Track 6 ripped and encoded successfully!', 'x', 'Track 3 ripped and encoded successfully!')) -join ',')
$fakeDir2 = Join-Path ([IO.Path]::GetTempPath()) "fake-cyanrip2-$PID"
New-Item -ItemType Directory -Path $fakeDir2 -Force | Out-Null
$state = Join-Path $fakeDir2 'crashed-once'
# Rips the -l tracks in order; crashes on track 6 the first time only (an eject, a flaky read)
$crashOnce = Join-Path $fakeDir2 'crash.ps1'
Set-Content -LiteralPath $crashOnce -Encoding ASCII -Value @"
`$list = `$args[[array]::IndexOf(`$args, '-l') + 1] -split ','
'Tracks:'
foreach (`$t in `$list) {
    if (`$t -eq '6' -and -not (Test-Path '$state')) { Set-Content '$state' 'x'; "Ripping and encoding track 6, progress - 30.00%"; exit -1073741819 }
    "Track `$t ripped and encoded successfully!"
}
"@
# Track 6 always crashes (a really bad track)
$crashAlways = Join-Path $fakeDir2 'always.ps1'
Set-Content -LiteralPath $crashAlways -Encoding ASCII -Value @"
`$list = `$args[[array]::IndexOf(`$args, '-l') + 1] -split ','
'Tracks:'
foreach (`$t in `$list) { if (`$t -eq '6') { exit -1073741819 }; "Track `$t ripped and encoded successfully!" }
"@
$silenceTimeoutMinutes = 5; $setupTimeoutMinutes = 20
function Write-Host { param($Object, $ForegroundColor) }
try {
    $script:SkippedTracks = @(); $script:Logged = @()
    [void](Invoke-CyanripWithAutoResume -CyanripArgs ((& $psArgs $crashOnce) + @('-l', '5,6,7,8')) -WorkDir $PSScriptRoot)
    Assert-Equal 'crash on track 6 once: 7 and 8 ripped first, then 6 again - nothing left skipped' '' ($script:SkippedTracks -join ',')
    Assert-Equal 'crash on track 6 once: logged as recovered' $true (@($script:Logged | Where-Object { $_ -eq 'Recovered on the retry: 6' }).Count -eq 1)

    $script:SkippedTracks = @(); $script:Logged = @()
    [void](Invoke-CyanripWithAutoResume -CyanripArgs ((& $psArgs $crashAlways) + @('-l', '5,6,7,8')) -WorkDir $PSScriptRoot)
    Assert-Equal 'track 6 fails again on the retry: it stays skipped' '6' ($script:SkippedTracks -join ',')
    Assert-Equal 'only one retry pass (no endless loop)' 1 @($script:Logged | Where-Object { $_ -like 'Retrying skipped*' }).Count
} finally {
    Remove-Item Function:\Write-Host -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $fakeDir2 -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "`nDisc-care hint (dirt / scratches)" -ForegroundColor Cyan
Import-Functions $rip @('Get-DiscCareHint', 'Write-DiscCareHint')
$hint = (Get-DiscCareHint) -join ' '
Assert-Equal 'hint names dirt, smudges and scratches' $true ($hint -match 'dirt' -and $hint -match 'smudges' -and $hint -match 'scratches')
Assert-Equal 'hint says how to clean it' $true ($hint -match 'lint-free cloth' -and $hint -match 'centre out')
$script:Shown = 0
function Write-Host { param($Object, $ForegroundColor) if ("$Object" -like "  Check the disc*" -or "$Object" -like "  Wipe it*") { $script:Shown++ } }
$script:DiscCareHintShown = $false
Write-DiscCareHint -Once; Write-DiscCareHint -Once
Assert-Equal '-Once: shown only the first time in a run' 2 $script:Shown
Write-DiscCareHint
Assert-Equal 'without -Once (final summary): shown again' 4 $script:Shown
Remove-Item Function:\Write-Host
$text2 = [IO.File]::ReadAllText((Resolve-Path $rip))
Assert-Equal 'hint shown live at the first crash / kill' $true ($text2 -match 'while \(\$result\.Killed -or \(Test-CyanripCrashExit \$result\.ExitCode\)\) \{[\s\S]{0,300}Write-DiscCareHint -Once')
Assert-Equal 'unreadable TOC message says dirty or scratched' $true ($text2.Contains('the disc is probably dirty or scratched'))
Assert-Equal 'timed choice: a letter answer swallows the Enter typed after it' $true ($text2 -match 'ReadKey\(\$true\)\.Key -eq \[ConsoleKey\]::Enter\) \{ break \}')

Write-Host "`n$script:Pass passed, $script:Fail failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
