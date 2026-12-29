# Tests for the progress bar shown while cyanrip runs (rip-audio.ps1, continue-rip-audio.ps1).
# Run: powershell -NoProfile -File tests\Test-RipProgress.ps1
# No drive is used: a small script stands in for cyanrip.

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -eq "$Actual") { $script:Pass++; Write-Host "  PASS $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $Name - expected '$Expected', got '$Actual'" -ForegroundColor Red }
}
function Get-Functions($File) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path (Join-Path $PSScriptRoot "..\$File")), [ref]$null, [ref]$null)
    $all = @{}
    foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $all[$f.Name] = $f.Extent.Text }
    $all
}
$rip = Get-Functions 'rip-audio.ps1'
$cont = Get-Functions 'continue-rip-audio.ps1'
$helpers = 'New-RipProgress', 'Update-RipProgress', 'Format-RipDuration', 'Get-RipProgressView', 'Show-RipProgress'
foreach ($n in $helpers) { . ([scriptblock]::Create($rip[$n])) }

Write-Host "`nPercentage and time" -ForegroundColor Cyan
$t0 = [datetime]'2026-12-04 20:00:00'
$p = New-RipProgress -Title 'x' -CyanripArgs @('-D', 'x')
Update-RipProgress $p 'Disc tracks:    3' $t0
Update-RipProgress $p 'Total time:     00:10:00.000' $t0
Assert-Equal 'nothing before the first track' $true ($null -eq (Get-RipProgressView $p $t0))
Update-RipProgress $p 'Ripping and encoding track 1, progress - 50.00%, ETA - 1m' $t0
$v = Get-RipProgressView $p $t0.AddSeconds(5)
Assert-Equal 'half of track 1 of 3' 16 $v.Percent
Assert-Equal 'too early for a time left' $true ($v.Status -like '*calculating*')
Assert-Equal 'track line' 'Track 1 of 3 - 50%' $v.Operation
Update-RipProgress $p 'Track 1 ripped and encoded successfully!' $t0.AddSeconds(100)
Update-RipProgress $p '    Duration:    00:05:00.500' $t0.AddSeconds(100)
$v = Get-RipProgressView $p $t0.AddSeconds(100)
Assert-Equal 'track 1 is 5 of the 10 minutes' 50 $v.Percent
Assert-Equal 'status' 'Disc 50% | Elapsed 1m | Left ~1m 40s | will finish at about 20:03' $v.Status
Update-RipProgress $p 'Ripping and encoding track 2, progress - 0.00%' $t0.AddSeconds(130)
$v = Get-RipProgressView $p $t0.AddSeconds(130)
Assert-Equal 'time left and finish time stay put during a track' '~1m 40s | will finish at about 20:03' (($v.Status -split 'Left ')[1])
Assert-Equal 'elapsed in whole minutes' 'Disc 50% | Elapsed 2m' (($v.Status -split ' \| Left')[0])
Update-RipProgress $p 'Ripping and encoding track 2, progress - 0.00%' $t0.AddSeconds(101)
Assert-Equal 'finished track not counted twice' 50 (Get-RipProgressView $p $t0.AddSeconds(101)).Percent
Assert-Equal 'silent drive is mentioned' 'Track 2 of 3 - 0% - nothing from the drive for 45s' (Get-RipProgressView $p $t0.AddSeconds(146)).Operation
Update-RipProgress $p 'Track 2 ripped and encoded successfully!' $t0.AddSeconds(150)
$before = (Get-RipProgressView $p $t0.AddSeconds(150)).Percent
Update-RipProgress $p '    Duration:    00:00:30.000' $t0.AddSeconds(150)
Assert-Equal 'a short track never moves it back' $true ((Get-RipProgressView $p $t0.AddSeconds(150)).Percent -ge $before)
Update-RipProgress $p 'Track 3 ripped and encoded successfully!' $t0.AddSeconds(200)
Update-RipProgress $p '    Duration:    00:04:30.000' $t0.AddSeconds(200)
Assert-Equal 'all done' 100 (Get-RipProgressView $p $t0.AddSeconds(200)).Percent

$r = New-RipProgress -Title 'x' -CyanripArgs @('-D', 'x', '-l', '9,10')
Update-RipProgress $r 'Disc tracks:    10' $t0
Update-RipProgress $r 'Total time:     00:40:00.000' $t0
Update-RipProgress $r 'Ripping and encoding track 10, progress - 0.00%' $t0
$r.Finished = @(9)
Assert-Equal 'resume: percentage of the tracks asked for' 50 (Get-RipProgressView $r $t0).Percent

Write-Host "`nBoth scripts" -ForegroundColor Cyan
foreach ($n in $helpers) { Assert-Equal "$n identical" $true ($cont[$n] -and ($rip[$n] -replace '\r', '') -ceq ($cont[$n] -replace '\r', '')) }

$fake = Join-Path ([IO.Path]::GetTempPath()) "fake-cyanrip-$PID.ps1"
@'
'Disc tracks:    2'; 'Total time:     00:02:00.000'
foreach ($t in 1, 2) {
    foreach ($x in 0, 25, 50, 75, 99) { "Ripping and encoding track $t, progress - $x.00%, ETA - 1s"; Start-Sleep -Milliseconds 300 }
    "Track $t ripped and encoded successfully!"; '    Duration:    00:01:00.000'
}
'Ripping errors: 0'
'@ | Set-Content -LiteralPath $fake -Encoding ASCII
try {
    foreach ($s in @{ Name = 'rip-audio.ps1'; F = $rip }, @{ Name = 'continue-rip-audio.ps1'; F = $cont }) {
        . ([scriptblock]::Create($s.F['Start-CyanripWithErrorDetection']))
        . ([scriptblock]::Create($s.F['Show-DriveSilence'])); $silenceNoticeMinutes = 2
        if ($s.F['Test-DiscTakenOut']) { . ([scriptblock]::Create($s.F['Test-DiscTakenOut'])) }
        $events = [System.Collections.ArrayList]::new()
        function Get-Command { [pscustomobject]@{ Source = (Get-Process -Id $PID).Path } }
        function Write-Log { param($m) }
        function Write-Progress { param($Id, $Activity, $Status, $PercentComplete, $CurrentOperation, [switch]$Completed)
            [void]$events.Add($(if ($Completed) { 'hide' } else { "draw $PercentComplete $Activity" })) }
        function Write-Host { param($Object, $ForegroundColor) [void]$events.Add('text') }
        $album = 'Album'; $driveLetter = 'X:'; $cdioErrorThreshold = 30; $silenceTimeoutMinutes = 5; $setupTimeoutMinutes = 20; $Disc = 0; $script:RipStagingRoot = $null
        $res = Start-CyanripWithErrorDetection -CyanripArgs @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $fake) -WorkDir $PSScriptRoot
        Remove-Item Function:\Get-Command, Function:\Write-Progress, Function:\Write-Host
        $draws = @($events | Where-Object { $_ -like 'draw*' })
        $textOverBar = 0; $shown = $false
        foreach ($e in $events) { if ($e -like 'draw*') { $shown = $true } elseif ($e -eq 'hide') { $shown = $false } elseif ($shown) { $textOverBar++ } }
        Assert-Equal "$($s.Name): run finished" '0/2' "$($res.ExitCode)/$($res.LastCompletedTrack)"
        Assert-Equal "$($s.Name): bar drawn with the album and drive" $true ($draws.Count -ge 3 -and $draws[0] -like '*Ripping Album (X:)')
        Assert-Equal "$($s.Name): no line written over the bar" 0 $textOverBar
        Assert-Equal "$($s.Name): bar removed at the end" $false $shown
    }
} finally { Remove-Item -LiteralPath $fake -Force -ErrorAction SilentlyContinue }

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
exit $script:Fail
