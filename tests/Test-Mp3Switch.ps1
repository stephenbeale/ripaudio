# Tests for the -Mp3 shortcut (2026-12-12: ".\rip-audio.ps1 -mp3" failed with
# "A parameter cannot be found that matches parameter name 'mp3'").
# Run: powershell -NoProfile -File tests\Test-Mp3Switch.ps1   (also under pwsh)

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -ceq "$Actual") { $script:Pass++; Write-Host "  PASS $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $Name - expected '$Expected', got '$Actual'" -ForegroundColor Red }
}
$rip = Join-Path $PSScriptRoot '..\rip-audio.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $rip), [ref]$null, [ref]$null)
$fn = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-OutputFormat' }, $true) | Select-Object -First 1
. ([scriptblock]::Create($fn.Extent.Text))

Assert-Equal 'no -Mp3 keeps the default' 'flac' (Resolve-OutputFormat -Format 'flac')
Assert-Equal 'no -Mp3 keeps an explicit -format' 'opus' (Resolve-OutputFormat -Format 'opus' -FormatGiven)
Assert-Equal '-Mp3 alone gives mp3' 'mp3' (Resolve-OutputFormat -Format 'flac' -Mp3)
Assert-Equal '-format flac -Mp3 gives flac,mp3' 'flac,mp3' (Resolve-OutputFormat -Format 'flac' -Mp3 -FormatGiven)
Assert-Equal '-format "flac, opus" -Mp3 appends mp3' 'flac,opus,mp3' (Resolve-OutputFormat -Format 'flac, opus' -Mp3 -FormatGiven)
Assert-Equal '-format mp3 -Mp3 is not doubled' 'mp3' (Resolve-OutputFormat -Format 'mp3' -Mp3 -FormatGiven)

$paramNames = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
Assert-Equal 'rip-audio.ps1 takes -Mp3' $true ($paramNames -contains 'Mp3')
$src = Get-Content -Raw -LiteralPath $rip
Assert-Equal '-Mp3 is resolved before the format check' $true ($src.IndexOf('$format = Resolve-OutputFormat') -lt $src.IndexOf('$formatList = $format -split'))

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed"
if ($script:Fail) { exit 1 }
