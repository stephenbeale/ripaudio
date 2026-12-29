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
$d = Get-CyanripResumeDecision -Requested (1..8) -LastCompleted 3 -RipStarted $true -DiscOut $true
Assert-Equal 'disc taken out: stop' 'stop' $d.Action
Assert-Equal 'disc taken out: names what is left' '4,5,6,7,8' ($d.Remaining -join ',')
$d = Get-CyanripResumeDecision -Requested (1..8) -LastCompleted 0 -RipStarted $true -SilentTracks 1
Assert-Equal 'one silent track: skipped' 'skip' $d.Action
$d = Get-CyanripResumeDecision -Requested (2..8) -LastCompleted 0 -RipStarted $true -SilentTracks 2
Assert-Equal 'two silent tracks in a row: stop' 'stop' $d.Action

Write-Host "`nWiring in rip-audio.ps1" -ForegroundColor Cyan
$text = [IO.File]::ReadAllText((Resolve-Path $rip))
$setup = if ($text -match '(?m)^\$setupTimeoutMinutes = (\d+)') { [int]$Matches[1] }
Assert-Equal 'setup limit: above the slowest good disc (5m23s), at most 8 minutes' $true ($setup -ge 7 -and $setup -le 8)
$cont = [IO.File]::ReadAllText((Resolve-Path (Join-Path $PSScriptRoot '..\continue-rip-audio.ps1')))
Assert-Equal 'no question to the drive without a time limit' 0 ([regex]::Matches("$text$cont", '(?m)^[^#\r\n]*& cyanrip\b').Count)
Assert-Equal 'setup phase has its own longer limit' $true ($text.Contains('$limit = if ($ripStarted) { $silenceTimeoutMinutes } else { $setupTimeoutMinutes }'))
Assert-Equal 'the timeout names the next requested track, not last+1' $true ($text.Contains('$failedTrack = Get-NextTrackToRip -CyanripArgs $CyanripArgs -LastCompleted $lastCompletedTrack'))
Assert-Equal 'cyanrip is killed in a finally (Ctrl+C leaves no orphan)' $true ($text -match '\} finally \{\s+if \(-not \$proc\.HasExited\) \{\s+try \{ \$proc\.Kill\(\)')
Assert-Equal 'the result says whether a track started' $true ($text.Contains('RipStarted = $ripStarted'))

Write-Host "`nStart-CyanripWithErrorDetection against a fake cyanrip (tiny limits)" -ForegroundColor Cyan
Import-Functions $rip @('Start-CyanripWithErrorDetection', 'Show-DriveSilence', 'Test-DiscTakenOut', 'Invoke-CyanripQuery', 'Invoke-CyanripWithAutoResume', 'Test-CyanripCrashExit', 'Remove-EmptyRipFiles', 'New-RipProgress', 'Update-RipProgress', 'Format-RipDuration', 'Get-RipProgressView', 'Show-RipProgress')
function Get-Command { [pscustomobject]@{ Source = (Get-Process -Id $PID).Path } }
function Write-Log { param($m) $script:Logged += "$m" }
function Write-Progress { param($Id, $Activity, $Status, $PercentComplete, $CurrentOperation, [switch]$Completed) }
$album = 'Album'; $driveLetter = 'X:'; $cdioErrorThreshold = 30; $Disc = 0; $script:RipStagingRoot = $null; $silenceNoticeMinutes = 1 / 60; $script:DriveStuck = $false; $script:SkippedTracks = @()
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

    Write-Host "`nGiving up early" -ForegroundColor Cyan
    $script:Logged = @(); $silenceTimeoutMinutes = 2 / 60; $setupTimeoutMinutes = 3 / 60
    $res = Invoke-CyanripWithAutoResume -CyanripArgs (& $psArgs $silentSetup) -WorkDir $PSScriptRoot 6>$null
    Assert-Equal 'silent setup: tried once, not twice' 1 @($script:Logged | Where-Object { $_ -like 'Setup timeout*' }).Count
    Assert-Equal 'silent setup: says so while it waits' $true (@($script:Logged | Where-Object { $_ -like 'Nothing from the drive*' }).Count -ge 1)
    Assert-Equal 'silent setup: the reason is kept' $true ("$($script:StuckReason)" -like '*could not start reading*')

    $script:Logged = @(); $script:SkippedTracks = @(); $silenceTimeoutMinutes = 1 / 60; $setupTimeoutMinutes = 30 / 60
    $res = Invoke-CyanripWithAutoResume -CyanripArgs ((& $psArgs $silentTrack) + @('-l', '1,2,3,4,5,6')) -WorkDir $PSScriptRoot 6>$null
    Assert-Equal 'every track hangs: stops after two' 2 @($script:Logged | Where-Object { $_ -like 'Silence timeout*' }).Count
    Assert-Equal 'every track hangs: all named as not ripped' '1,2,3,4,5,6' ($script:SkippedTracks -join ',')

    $setupTimeoutMinutes = 2 / 60
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $lines = @(Invoke-CyanripQuery -Arguments (& $psArgs $silentSetup) -LimitMinutes (2 / 60) 6>$null)
    Assert-Equal 'question never answered: stops waiting' $true ($script:DriveStuck -and $lines.Count -eq 0 -and $sw.Elapsed.TotalSeconds -lt 20)
    $sw.Restart(); [void](Invoke-CyanripQuery -Arguments (& $psArgs $silentSetup)); $res = Invoke-CyanripWithAutoResume -CyanripArgs (& $psArgs $silentSetup) -WorkDir $PSScriptRoot
    Assert-Equal 'and neither asks nor rips from that drive again' $true ($res.Killed -and $sw.Elapsed.TotalSeconds -lt 1)
    $script:DriveStuck = $false
    $quick = New-Fake 'quick.ps1' "'Disc tracks:    12'; [Console]::Error.WriteLine('a warning')"
    $lines = @(Invoke-CyanripQuery -Arguments (& $psArgs $quick) -LimitMinutes 1)
    Assert-Equal 'a drive that answers: every line, errors too' 'Disc tracks:    12|a warning' ($lines -join '|')

    Write-Host "`
The disc is taken out" -ForegroundColor Cyan
    Assert-Equal 'no message from Windows: the drive is not asked' $false (Test-DiscTakenOut -DriveLetter 'X:' -Probe { $false })
    [void](New-Event -SourceIdentifier 'ripaudio-disc-out')
    Assert-Equal 'message, but the disc is still there: goes on' $false (Test-DiscTakenOut -DriveLetter 'X:' -Probe { $true })
    [void](New-Event -SourceIdentifier 'ripaudio-disc-out')
    Assert-Equal 'message and an empty drive: taken out' $true (Test-DiscTakenOut -DriveLetter 'X:' -Probe { $false })
    Assert-Equal 'the message is used up' 0 @(Get-Event -SourceIdentifier 'ripaudio-disc-out' -ErrorAction SilentlyContinue).Count

    Write-Host "`
Remove-EmptyRipFiles" -ForegroundColor Cyan
    $left = Join-Path $fakeDir 'Album [x]'; [void][IO.Directory]::CreateDirectory($left)
    foreach ($n in '01 - Unknown track.mp3', 'Unknown disc.cue', 'Unknown disc.log', 'notes.txt') { [IO.File]::WriteAllText("$left\$n", '') }
    Remove-EmptyRipFiles $left 6>$null
    Assert-Equal 'empty rip files go, anything else stays' 'notes.txt' ((Get-ChildItem -LiteralPath $left).Name -join ',')
    [IO.File]::WriteAllText("$left\old.log", 'kept'); (Get-Item -LiteralPath "$left\old.log").CreationTime = (Get-Date).AddDays(-2)
    [IO.File]::WriteAllText("$left\01 - A.mp3", ''); [IO.File]::WriteAllText("$left\Unknown disc.log", 'read errors')
    Remove-EmptyRipFiles $left 6>$null
    Assert-Equal 'the failed rip''s own log goes, an older one stays' 'notes.txt,old.log' ((Get-ChildItem -LiteralPath $left | Sort-Object Name).Name -join ',')
    Remove-Item -LiteralPath "$left\old.log"
    [IO.File]::WriteAllText("$left\01 - A.mp3", 'sound'); [IO.File]::WriteAllText("$left\02 - B.mp3", '')
    Remove-EmptyRipFiles $left -AndFolder 6>$null
    Assert-Equal 'a folder with sound in it is not touched' 3 @(Get-ChildItem -LiteralPath $left).Count
    Remove-Item -LiteralPath $left -Recurse; [void][IO.Directory]::CreateDirectory($left); [IO.File]::WriteAllText("$left\01 - A.mp3", '')
    Remove-EmptyRipFiles $left -AndFolder 6>$null
    Assert-Equal 'nothing left: the folder goes too' $false (Test-Path -LiteralPath $left)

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

Write-Host "`n$script:Pass passed, $script:Fail failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
