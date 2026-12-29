# Tests for -Unattended (2026-12-22): RipDisc's Windows app runs rip-audio.ps1 with its output
# in a Music tab and cannot answer prompts, so every prompt gets a safe answer, and a
# question with no safe answer stops the rip (exit 3) instead of guessing.
# Run: powershell -NoProfile -File tests\Test-UnattendedMode.ps1   (also under pwsh)

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -ceq "$Actual") { $script:Pass++; Write-Host "  PASS $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $Name - expected '$Expected', got '$Actual'" -ForegroundColor Red }
}
$scriptPath = Join-Path $PSScriptRoot '..\rip-audio.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $scriptPath), [ref]$null, [ref]$null)
$fn = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-UnattendedAnswer' }, $true) | Select-Object -First 1
. ([scriptblock]::Create($fn.Extent.Text))

function A([string]$p) { $r = Get-UnattendedAnswer -Prompt $p; if ($r.Stop) { "STOP" } else { "$($r.Answer)" } }

Write-Host "`nAnswers" -ForegroundColor Cyan
Assert-Equal 'release: the best match' '1' (A 'Enter release number (1-4)')
Assert-Equal 'no metadata: carry on' 'y' (A 'Continue without metadata and fix after ripping? (Y/n)')
Assert-Equal 'data error: skip' 's' (A '  Choice (R/s)')
Assert-Equal 'MusicBrainz required and down: quit' 'q' (A 'Choice (R/q)')
Assert-Equal 'long path: carry on' 'y' (A 'Continue anyway? (y/N)')
Assert-Equal 'label mismatch: no' 'n' (A 'Rip from D: anyway? (y/N)')
Assert-Equal 'queue disc: quit' 'Q' (A 'Insert disc for [X], press Enter to continue (S to skip, Q to quit)')
Assert-Equal 'folder exists (2 options): Abort' '2' (A 'Enter 1, 2, or 3')
Assert-Equal 'folder exists (3 options): the last one' '3' (A 'Enter 1, 2, 3, or 4')
Assert-Equal 'one option menu' '1' (A 'Enter 1, or 2')
Assert-Equal 'artist: skip' '' (A 'Artist name (optional, press Enter to skip)')
Assert-Equal 'unknown prompt: Enter' '' (A 'Something new? (Y/n)')

Write-Host "`nStops" -ForegroundColor Cyan
Assert-Equal 'album name needed' 'STOP' (A 'Album name (required)')
Assert-Equal 'output drive not ready' 'STOP' (A 'Enter a different output drive (or Ctrl+C to abort)')
Assert-Equal 'no drive given' 'STOP' (A 'Select drive (1-2)')
Assert-Equal 'clean the disc' 'STOP' (A '  Clean the disc and reinsert it, then press Enter to retry')

Write-Host "`nEvery Read-Host prompt in the script has a deliberate answer" -ForegroundColor Cyan
$prompts = [regex]::Matches((Get-Content -Raw $scriptPath), 'Read-Host\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
foreach ($p in $prompts) {
    $sample = $p -replace '\$\([^)]*\)', '1' -replace '\$\w+', 'D:'
    $r = Get-UnattendedAnswer -Prompt $sample
    $known = $r.Stop -or $sample -match '^(Enter release|Continue without|\s*Choice|Continue anyway|Press Enter|Artist name|Enter version suffix|Output drive|Rip from|Insert disc|Album name|Enter a different|Select drive|\s*Clean the disc)'
    Assert-Equal "known: $sample" 'True' "$([bool]$known)"
}

Write-Host "`n$script:Pass passed, $script:Fail failed"
if ($script:Fail) { exit 1 }
