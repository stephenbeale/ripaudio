# Tests for "overwrite partial files and continue" (2026-12-22). Runs the resume block
# taken from rip-audio.ps1 itself against real temp files; no disc needed.
# Run: powershell -NoProfile -File tests\Test-OverwritePartial.ps1   (also under pwsh)

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -ceq "$Actual") { $script:Pass++; Write-Host "  PASS $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $Name - expected '$Expected', got '$Actual'" -ForegroundColor Red }
}
$path = (Resolve-Path (Join-Path $PSScriptRoot '..\rip-audio.ps1')).Path
$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
$fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Remove-PartialTrackFiles' }, $true)
. ([scriptblock]::Create($fn.Extent.Text))
$found = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and
    $n.Clauses[0].Item1.Extent.Text -eq '$totalTrackCount -and $existingAudioFiles.Count -gt 0' }, $true))
Assert-Equal 'resume block found once' 1 $found.Count
$block = [scriptblock]::Create($found[0].Extent.Text)

# Stand-ins for the parts that need a disc, a keyboard or the rest of the script
function Test-TrackIntegrity { param($FilePath) (Get-Item -LiteralPath $FilePath).Length -gt 10 }
function Write-Log { param($m) }
function Show-QuestionHint { }
function Enable-ConsoleClose { }
function Stop-WithError { param($Step, $Message) throw "STOP: $Message" }
function Read-ExistingFolderChoice { param($Count, $Folder) $script:asked++; $script:answer }

function Invoke-Resume([hashtable]$Files, $Total, [bool]$Overwrite, [string]$Answer = '1', [int]$Disc = 0, [bool]$Queue = $false, [string]$Lock) {
    $finalOutputDir = Join-Path ([IO.Path]::GetTempPath()) ('ripaudio-partial-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $finalOutputDir | Out-Null
    $handle = $null
    try {
        foreach ($name in $Files.Keys) { [IO.File]::WriteAllBytes((Join-Path $finalOutputDir $name), [byte[]]::new($Files[$name])) }
        if ($Lock) { $handle = [IO.File]::Open((Join-Path $finalOutputDir $Lock), 'Open', 'Read', 'None') }
        $existingAudioFiles = @(Get-ChildItem -LiteralPath $finalOutputDir -File)
        $totalTrackCount = $Total; $DiscNum = $Disc
        $script:OverwritePartial = $Overwrite; $script:IsProcessingQueue = $Queue
        $script:ResumeTrackList = $null; $script:SkipRip = $false; $script:asked = 0; $script:answer = $Answer
        $err = ''
        try { . $block 6>$null } catch { $err = "$_" }
        if ($handle) { $handle.Dispose(); $handle = $null }
        return [pscustomobject]@{
            List = $script:ResumeTrackList; Asked = $script:asked; Skip = $script:SkipRip; Err = $err
            Left = (@(Get-ChildItem -LiteralPath $finalOutputDir -File | Sort-Object Name | ForEach-Object { $_.Name }) -join '|')
        }
    } finally {
        if ($handle) { $handle.Dispose() }
        Remove-Item -LiteralPath $finalOutputDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
$mixed = @{ '01 - A.mp3' = 100; '02 - B.mp3' = 100; '03 - C.mp3' = 0 }

Write-Host "`nOverwrite partial files and continue" -ForegroundColor Cyan
$r = Invoke-Resume $mixed 5 $true
Assert-Equal 'rips the partial and missing tracks' '3,4,5' $r.List
Assert-Equal 'good tracks kept, partial deleted' '01 - A.mp3|02 - B.mp3' $r.Left
Assert-Equal 'no second menu' 0 $r.Asked
$r = Invoke-Resume @{ '1.01 - Respect.mp3' = 0 } 16 $true
Assert-Equal 'only a 0-byte track 1 (Otis Redding): full rip' '' $r.List
Assert-Equal 'the empty file is gone' '' $r.Left
Assert-Equal 'not asked again' 0 $r.Asked
$r = Invoke-Resume @{ '01 - A.mp3' = 100; '01 - Old.mp3' = 0; '02 - B.mp3' = 0 } 2 $true
Assert-Equal 'a track that also has a good file is not ripped again' '2' $r.List
Assert-Equal 'the good file stays' '01 - A.mp3' $r.Left
$r = Invoke-Resume @{ '01 - A.mp3' = 100; '02 - B.mp3' = 100 } 2 $true '1'
Assert-Equal 'finished album still asks' 1 $r.Asked
Assert-Equal 'finished album untouched' '01 - A.mp3|02 - B.mp3' $r.Left

Write-Host "`nResume from the usual menu and the queue" -ForegroundColor Cyan
$r = Invoke-Resume $mixed 5 $false '1'
Assert-Equal 'asked' 1 $r.Asked
Assert-Equal 'same tracks' '3,4,5' $r.List
Assert-Equal 'partial file deleted (it used to stay)' '01 - A.mp3|02 - B.mp3' $r.Left
$r = Invoke-Resume $mixed 5 $false '1' 0 $true
Assert-Equal 'queue: same, no question' '3,4,5 0' "$($r.List) $($r.Asked)"
Assert-Equal 'queue: partial file deleted' '01 - A.mp3|02 - B.mp3' $r.Left

Write-Host "`nSafety" -ForegroundColor Cyan
$r = Invoke-Resume @{ '1.01 - A.mp3' = 0; '2.01 - A.mp3' = 100; '2.02 - B.mp3' = 0 } 3 $false '1' 2
Assert-Equal 'another disc in a shared folder is left alone' '1.01 - A.mp3|2.01 - A.mp3' $r.Left
$r = Invoke-Resume $mixed 5 $true '1' 0 $false '03 - C.mp3'
Assert-Equal 'a file that cannot be deleted stops the run' $true ($r.Err -like 'STOP: Could not delete 1*03 - C.mp3*')

$text = Get-Content -Raw -LiteralPath $path
Assert-Equal 'first menu offers it as [2]' $true ($text -match '\[2\] No  - overwrite partial files and continue')
Assert-Equal 'the flag is only set by that menu' 1 ([regex]::Matches($text, '\$script:OverwritePartial = \$true')).Count

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
