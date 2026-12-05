# Tests for look-alike releases in the release picker (2026-12-05, Rod Stewart "Still the
# Same... Great Rock Classics of Our Time"): GB with "..." and XE with the ellipsis
# character were offered as two releases with the same 14 tracks.
# Run: powershell -NoProfile -File tests\Test-ReleaseLookalikes.ps1   (also under pwsh)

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
$ripAudio = Join-Path $PSScriptRoot '..\rip-audio.ps1'
Import-Functions $ripAudio @('ConvertTo-PlainPunctuation', 'Group-LookalikeReleases', 'Split-CellText', 'Format-ReleaseTable')

$ell = [string][char]0x2026
$tracks = "Have You Ever Seen the Rain`nFooled Around and Fell in Love`nLay Down Sally"
function New-Row($n, $album, $country, $year = '2006', $key = $tracks, $notes = '') {
    [pscustomobject]@{ Number = $n; Artist = 'Rod Stewart'; Album = $album; Country = $country; Year = $year; Tracks = '14'
        First = 'Have You Ever Seen the Rain'; Last = 'Lay Down Sally'; Notes = $notes; TrackKey = $key }
}

Write-Host "`nConvertTo-PlainPunctuation" -ForegroundColor Cyan
Assert-Equal 'ellipsis character' 'Still the Same... Great' (ConvertTo-PlainPunctuation "Still the Same$ell Great")
Assert-Equal 'curly quotes' "Don't say `"no`"" (ConvertTo-PlainPunctuation "Don$([char]0x2019)t say $([char]0x201C)no$([char]0x201D)")
Assert-Equal 'dashes and non-breaking space' 'A - B-C' (ConvertTo-PlainPunctuation "A$([char]0x00A0)$([char]0x2013) B$([char]0x2010)C")
Assert-Equal 'plain text unchanged' 'Vauxhall and I' (ConvertTo-PlainPunctuation 'Vauxhall and I')

Write-Host "`nRod Stewart: only the dots and the country differ" -ForegroundColor Cyan
$g = @(Group-LookalikeReleases -Rows @((New-Row 1 'Still the Same... Great Rock Classics of Our Time' 'GB'), (New-Row 2 "Still the Same$ell Great Rock Classics of Our Time" 'XE')))
Assert-Equal 'one row' 1 $g.Count
Assert-Equal 'countries joined' 'GB, XE' $g[0].Country
Assert-Equal 'album in plain dots' 'Still the Same... Great Rock Classics of Our Time' $g[0].Album
Assert-Equal 'uses the plain-dots release' 0 $g[0].Index
Assert-Equal 'stands for both' '1,2' ($g[0].Members -join ',')

$g = @(Group-LookalikeReleases -Rows @((New-Row 1 "Still the Same$ell Great Rock Classics of Our Time" 'XE' '2007'), (New-Row 2 'Still the Same... Great Rock Classics of Our Time' 'GB' '2006')))
Assert-Equal 'plain-dots release preferred even when listed second' 1 $g[0].Index
Assert-Equal 'earliest year' '2006' $g[0].Year

Write-Host "`nNot merged" -ForegroundColor Cyan
$g = @(Group-LookalikeReleases -Rows @((New-Row 1 'Same Title' 'GB'), (New-Row 2 'Same Title' 'US' '2006' "Have You Ever Seen the Rain`nBonus Track`nLay Down Sally")))
Assert-Equal 'different track names stay two rows' 2 $g.Count
Assert-Equal 'second row keeps its cyanrip number' 1 $g[1].Index
$g = @(Group-LookalikeReleases -Rows @((New-Row 1 'Same Title' 'GB' '2006' ''), (New-Row 2 'Same Title' 'XE' '2006' '')))
Assert-Equal 'unknown track names are never merged' 2 $g.Count
$g = @(Group-LookalikeReleases -Rows @((New-Row 1 'Same Title' 'GB'), (New-Row 2 'Same Title' 'XE'), (New-Row 3 'Other Title' 'US')))
Assert-Equal 'three releases, two alike: two rows' 2 $g.Count
Assert-Equal 'renumbered 1..n' '1,2' (($g | ForEach-Object { $_.Number }) -join ',')
Assert-Equal 'third release is used for row 2' 2 $g[1].Index

Write-Host "`nTable" -ForegroundColor Cyan
$g = @(Group-LookalikeReleases -Rows @((New-Row 1 'Still the Same... Great Rock Classics of Our Time' 'GB'), (New-Row 2 "Still the Same$ell Great Rock Classics of Our Time" 'XE')))
$text = (@(Format-ReleaseTable -Rows $g -MaxWidth 120) | ForEach-Object { $_.Text }) -join "`n"
Assert-Equal 'table shows GB, XE' $true ($text -match 'GB, XE')
Assert-Equal 'no ellipsis character in the table' $false ($text.Contains($ell))

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
