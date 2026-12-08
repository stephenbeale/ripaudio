# Tests for Read-ExistingFolderChoice (2026-12-08): the "folder already exists" menus
# ([1] Continue / [2] Abort, and the resume / version-suffix menus) gain one more option
# that opens the folder in Explorer, then asks again.
# Run: powershell -NoProfile -File tests\Test-OpenFolderChoice.ps1   (also under pwsh)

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
Import-Functions (Join-Path $PSScriptRoot '..\rip-audio.ps1') @('Read-ExistingFolderChoice')

$folder = Join-Path ([IO.Path]::GetTempPath()) ("ripaudio-open-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $folder | Out-Null
try {
    function Invoke-Menu([int]$Count, [string[]]$Answers, [string]$Dir = $folder) {
        $script:queue = [System.Collections.Queue]::new(); foreach ($a in $Answers) { $script:queue.Enqueue($a) }
        $script:prompts = @(); $script:opened = @()
        $r = Read-ExistingFolderChoice -Count $Count -Folder $Dir `
            -Reader { param($p) $script:prompts += $p; if ($script:queue.Count) { $script:queue.Dequeue() } else { $null } } `
            -Opener { param($d) $script:opened += $d } 6>$null
        return $r
    }

    Write-Host "`nTwo-option menu ([1] Continue / [2] Abort)" -ForegroundColor Cyan
    Assert-Equal '1 is returned' '1' (Invoke-Menu 2 @('1'))
    Assert-Equal 'prompt names 3' 'Enter 1, 2, or 3' $script:prompts[0]
    Assert-Equal '3 opens the folder, then asks again' '2' (Invoke-Menu 2 @('3', '2'))
    Assert-Equal 'opened once, the right folder' $folder ($script:opened -join '|')
    Assert-Equal 'asked twice' 2 $script:prompts.Count
    Assert-Equal 'bad answer asks again' '1' (Invoke-Menu 2 @('x', '9', ' 1 '))
    Assert-Equal 'end of input gives the last option (Abort), no endless loop' '2' (Invoke-Menu 2 @())

    Write-Host "`nThree-option menu (resume)" -ForegroundColor Cyan
    Assert-Equal 'prompt names 4' 'Enter 1, 2, 3, or 4' $(Invoke-Menu 3 @('3') | Out-Null; $script:prompts[0])
    Assert-Equal '4 opens, 3 still means abort' '3' (Invoke-Menu 3 @('4', '3'))
    Assert-Equal 'opened' 1 $script:opened.Count

    Write-Host "`nFolder gone" -ForegroundColor Cyan
    Assert-Equal 'missing folder: nothing opened, asked again' '1' (Invoke-Menu 2 @('3', '1') (Join-Path $folder 'nope'))
    Assert-Equal 'not opened' 0 $script:opened.Count

    Write-Host "`nEvery folder menu in rip-audio.ps1 uses it" -ForegroundColor Cyan
    $text = Get-Content -Raw (Join-Path $PSScriptRoot '..\rip-audio.ps1')
    Assert-Equal 'five menus' 5 ([regex]::Matches($text, 'Read-ExistingFolderChoice -Count')).Count
    Assert-Equal 'no hand-rolled 1/2 loops left' 0 ([regex]::Matches($text, 'Read-Host "Enter 1(, 2,)? or [23]"')).Count
} finally {
    Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
