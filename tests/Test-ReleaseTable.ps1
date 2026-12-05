# Tests for Format-ReleaseTable (2026-12-05, Morrissey - Vauxhall and I): the "Multiple
# releases found" list was one long line per release and hard to compare. It is now a
# bordered table: shared values once above it, #/Country/Year/Tracks as columns, the year
# only (not the full date), long cells wrapped so it fits the console.
# Run: powershell -NoProfile -File tests\Test-ReleaseTable.ps1   (also under pwsh)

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
Import-Functions $ripAudio @('Split-CellText', 'Format-ReleaseTable', 'ConvertTo-PlainPunctuation', 'Group-LookalikeReleases')

function New-Row($n, $country, $year, $notes = '', $album = 'Vauxhall and I', $last = 'Speedway') {
    [pscustomobject]@{ Number = $n; Artist = 'Morrissey'; Album = $album; Country = $country; Year = $year
        Tracks = '11'; First = 'Now My Heart Is Full'; Last = $last; Notes = $notes }
}
$rows = @((New-Row 1 'US' '1994'), (New-Row 2 'GB' '1994'), (New-Row 6 'XE' '1994' 'CD-Matrix: 827797 2 @ 3 1-1-1-NL'))

Write-Host "`nShared values above, differing ones as columns" -ForegroundColor Cyan
$t = @(Format-ReleaseTable -Rows $rows -MaxWidth 120)
$common = @($t | Where-Object { $_.Kind -eq 'common' } | ForEach-Object { $_.Text.Trim() })
Assert-Equal 'artist, album, first and last track said once' 'Artist: Morrissey|Album: Vauxhall and I|First track: Now My Heart Is Full|Last track: Speedway' ($common -join '|')
$head = @($t | Where-Object { $_.Kind -eq 'heading' })[0].Text
Assert-Equal 'columns' '| # | Country | Year | Tracks | Notes                            |' $head
$body = @($t | Where-Object { $_.Kind -eq 'row' } | ForEach-Object { $_.Text })
Assert-Equal 'a row; track count is just the number' '| 1 | US      | 1994 | 11     |                                  |' $body[0]
Assert-Equal 'one line per release when it fits' 3 $body.Count
Assert-Equal 'every line the same width' 1 @($t | Where-Object { $_.Kind -ne 'common' } | ForEach-Object { $_.Text.Length } | Sort-Object -Unique).Count
Assert-Equal 'starts and ends with a border' 'border|border' "$($t[4].Kind)|$($t[-1].Kind)"

Write-Host "`nColumns that differ, empty ones, narrow console" -ForegroundColor Cyan
$t2 = @(Format-ReleaseTable -Rows @((New-Row 1 'US' '1994'), (New-Row 2 'GB' '1994' '' 'Vauxhall and I (Definitive Master)')) -MaxWidth 60)
$head2 = @($t2 | Where-Object { $_.Kind -eq 'heading' })[0].Text
Assert-Equal 'a differing album becomes a column' $true ($head2 -match '\| Album')
Assert-Equal 'Notes dropped when empty on every row' $false ($head2 -match 'Notes')
Assert-Equal 'fits the width' $true ((@($t2 | Where-Object { $_.Kind -ne 'common' } | ForEach-Object { $_.Text.Length }) | Measure-Object -Maximum).Maximum -le 60)
Assert-Equal 'a long album wraps onto more lines' $true (@($t2 | Where-Object { $_.Kind -eq 'row' }).Count -gt 2)
$t3 = @(Format-ReleaseTable -Rows @((New-Row 1 'US' '1994')) -MaxWidth 120)
Assert-Equal 'a single row keeps every value in the table' 0 @($t3 | Where-Object { $_.Kind -eq 'common' }).Count
Assert-Equal 'a single row has no # column' '| Artist    | Album          | Country | Year | Tracks | First track          | Last track |' @($t3 | Where-Object { $_.Kind -eq 'heading' })[0].Text

Write-Host "`nrip-audio.ps1 wiring" -ForegroundColor Cyan
$src = [IO.File]::ReadAllText((Resolve-Path $ripAudio))
Assert-Equal 'the picker prints the table (look-alike releases merged first)' $true ($src.Contains('Format-ReleaseTable -Rows $groups') -and $src.Contains('Group-LookalikeReleases -Rows $pickRows'))
Assert-Equal 'year only, from the release date' $true ($src.Contains('Year    = if ("$($rel.date)" -match ''^(\d{4})'')'))
Assert-Equal 'a single release is shown too' $true ($src -match '(?s)if \(\$releases\.Count -eq 1\) \{\s*Write-Host "Release found in MusicBrainz:"')
Assert-Equal 'the old one-line format is gone' $false ($src.Contains('Last track: $($names[-1].title))'))

Write-Host "`n$script:Pass passed, $script:Fail failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
