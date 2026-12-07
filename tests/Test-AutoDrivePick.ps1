# Tests for Select-AutoAudioDrive (2026-12-07): with two drives rip-audio.ps1 always asked
# "Select drive (1-2)". It now takes the first free drive with an audio CD, else the only
# free drive, and only asks when that is not clear.
# Run: powershell -NoProfile -File tests\Test-AutoDrivePick.ps1   (also under pwsh)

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
$root = Join-Path $PSScriptRoot '..'
Import-Functions (Join-Path $root 'rip-audio.ps1') @('Select-AutoAudioDrive')

$drives = @([pscustomobject]@{ Drive = 'D:'; Name = 'GP75N' }, [pscustomobject]@{ Drive = 'G:'; Name = 'GP75N' }, [pscustomobject]@{ Drive = 'H:'; Name = 'BU40N' })
function Get-Labels($map) { $m = $map; { param($l) $m[$l] }.GetNewClosure() }

Write-Host "`nSelect-AutoAudioDrive" -ForegroundColor Cyan
$r = Select-AutoAudioDrive -Drives $drives -LabelOf (Get-Labels @{ 'D:' = 'Audio CD'; 'G:' = 'Audio CD'; 'H:' = $null })
Assert-Equal 'two audio CDs: the first is taken' 'D:' $r.Drive.Drive
Assert-Equal '... and the other is offered' 'G:' (@($r.OtherAudio | ForEach-Object { $_.Drive }) -join ',')
$r = Select-AutoAudioDrive -Drives $drives -BusyLetters @('D:') -LabelOf (Get-Labels @{ 'D:' = 'Audio CD'; 'G:' = 'Audio CD' })
Assert-Equal 'D: busy: the next free audio CD (G:)' 'G:' $r.Drive.Drive
Assert-Equal '... nothing else offered' 0 @($r.OtherAudio).Count
$r = Select-AutoAudioDrive -Drives $drives -LabelOf (Get-Labels @{ 'D:' = 'MOVIE_DVD'; 'G:' = $null; 'H:' = 'Audio CD' })
Assert-Equal 'a DVD in the first drive is passed over' 'H:' $r.Drive.Drive
$r = Select-AutoAudioDrive -Drives $drives -BusyLetters @('D:', 'H:') -LabelOf (Get-Labels @{})
Assert-Equal 'no audio CD, one free drive: that drive' 'G:' $r.Drive.Drive
Assert-Equal 'no audio CD, several free drives: ask' $true ($null -eq (Select-AutoAudioDrive -Drives $drives -LabelOf (Get-Labels @{})))
Assert-Equal 'every drive busy: ask (the prompt refuses busy ones)' $true ($null -eq (Select-AutoAudioDrive -Drives $drives -BusyLetters @('D:', 'G:', 'H:') -LabelOf (Get-Labels @{ 'D:' = 'Audio CD' })))
$asked = [System.Collections.Generic.List[string]]::new()
$null = Select-AutoAudioDrive -Drives $drives -BusyLetters @('D:') -LabelOf { param($l) $asked.Add($l); 'Audio CD' }.GetNewClosure()
Assert-Equal 'a busy drive is never read' $false ($asked -contains 'D:')

Write-Host "`nWiring in rip-audio.ps1" -ForegroundColor Cyan
$src = Get-Content -LiteralPath (Join-Path $root 'rip-audio.ps1') -Raw
Assert-Equal 'the auto pick runs before the drive prompt' $true ($src.IndexOf('Select-AutoAudioDrive -Drives $opticalDrives') -lt $src.IndexOf('Select drive (1-'))
Assert-Equal 'the prompt only runs when nothing was picked' $true ($src -match 'if \(-not \$Drive -and \$opticalDrives\.Count -gt 1\)')

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
