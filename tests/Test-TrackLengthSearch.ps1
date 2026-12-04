# Tests for the track-length search (2026-12-07): a disc whose ID MusicBrainz does not
# know (404) and whose barcode found nothing went straight to "Album name (required)".
# It was The Drifters - Saturday Night At The Movies, found by MusicBrainz's TOC search
# with every track within 1 s. Fixtures are that disc's real cyanrip -I -N output and the
# real TOC search answer (trimmed to the fields the script reads).
# Run: powershell -NoProfile -File tests\Test-TrackLengthSearch.ps1   (also under pwsh)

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
function Write-Log { param($Message) }
function Show-QuestionHint { }

$root = Join-Path $PSScriptRoot '..'
$fixtures = Join-Path $PSScriptRoot 'fixtures'
Import-Functions (Join-Path $root 'rip-audio.ps1') @(
    'Get-DiscTocQuery', 'Get-MusicBrainzAttachUrl', 'Find-ReleasesByTrackLengths',
    'Format-TrackLengthTable', 'Select-TrackLengthMatch', 'Get-ReleaseArtistCredit')
$script:TrackLengthCloseSeconds = 3

$cyanrip = @(Get-Content -LiteralPath (Join-Path $fixtures 'cyanrip-I-N-unknown-disc.txt') -Encoding UTF8)
$mbAnswer = Get-Content -LiteralPath (Join-Path $fixtures 'mb-toc-search-drifters.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$expectedToc = '1+10+115823+183+11888+23885+35630+45783+57773+68680+81963+93690+103678'

Write-Host "`nGet-DiscTocQuery" -ForegroundColor Cyan
Assert-Equal 'read from cyanrip''s MusicBrainz URL line' $expectedToc (Get-DiscTocQuery -CyanripOutput $cyanrip)
$noUrl = @($cyanrip | Where-Object { $_ -notmatch 'cdtoc/attach' })
Assert-Equal 'rebuilt from the Start/End LSN lines when the URL is missing' $expectedToc (Get-DiscTocQuery -CyanripOutput $noUrl)
Assert-Equal 'one string with newlines works too' $expectedToc (Get-DiscTocQuery -CyanripOutput @($noUrl -join "`r`n"))
Assert-Equal 'nothing to read gives $null' $true ($null -eq (Get-DiscTocQuery -CyanripOutput @('MusicBrainz query failed')))
Assert-Equal 'no output gives $null' $true ($null -eq (Get-DiscTocQuery -CyanripOutput @()))

Write-Host "`nFind-ReleasesByTrackLengths" -ForegroundColor Cyan
$asked = @()
$req = { param($u, $d) $script:askedUri = $u; $mbAnswer }
$rows = @(Find-ReleasesByTrackLengths -Toc $expectedToc -Request $req)
Assert-Equal 'asks the TOC search with track names' $true ($script:askedUri -like "https://musicbrainz.org/ws/2/discid/-?toc=$expectedToc&inc=artist-credits+recordings&fmt=json")
Assert-Equal 'the matching album comes first' 'Saturday Night At The Movies' $rows[0].Album
Assert-Equal '... with its artist' 'The Drifters' $rows[0].Artist
Assert-Equal '... every track within 1 s' $true ($rows[0].MaxOff -le 1)
Assert-Equal '... all 10 track names' 10 @($rows[0].Tracks).Count
Assert-Equal '... first track name' 'Up on the Roof' $rows[0].Tracks[0]
Assert-Equal '... one disc' '1 of 1' "$($rows[0].DiscNum) of $($rows[0].TotalDiscs)"
Assert-Equal 'the others are 20 s or more off' $true (@($rows | Select-Object -Skip 1 | Where-Object { $_.MaxOff -lt 20 }).Count -eq 0)
Assert-Equal 'same artist/album/names shown once (6 releases -> 5 rows)' 5 $rows.Count
Assert-Equal 'MusicBrainz busy gives no rows' 0 @(Find-ReleasesByTrackLengths -Toc $expectedToc -Request { param($u, $d) throw 'HTTP 503' }).Count
Assert-Equal 'no releases gives no rows' 0 @(Find-ReleasesByTrackLengths -Toc $expectedToc -Request { param($u, $d) [pscustomobject]@{ releases = @() } }).Count
Assert-Equal 'a bad TOC asks nothing' 0 @(Find-ReleasesByTrackLengths -Toc '1+10+5' -Request { param($u, $d) throw 'should not be asked' }).Count
# A release whose medium has a different track count is not offered
$other = [pscustomobject]@{ releases = @([pscustomobject]@{ id = 'x'; title = 'Eleven'; media = @([pscustomobject]@{ position = 1; tracks = @(1..11 | ForEach-Object { [pscustomobject]@{ title = "T$_"; length = 1000 } }) }) }) }
Assert-Equal 'a different track count is not offered' 0 @(Find-ReleasesByTrackLengths -Toc $expectedToc -Request { param($u, $d) $other }).Count
# Disc 2 of a two-disc set: the medium with 10 tracks, its position kept
$set = [pscustomobject]@{ releases = @([pscustomobject]@{ id = 'y'; title = 'Set'; media = @(
    [pscustomobject]@{ position = 1; tracks = @(1..12 | ForEach-Object { [pscustomobject]@{ title = "A$_"; length = 1000 } }) },
    [pscustomobject]@{ position = 2; tracks = $mbAnswer.releases[4].media[0].tracks }) }) }
$setRows = @(Find-ReleasesByTrackLengths -Toc $expectedToc -Request { param($u, $d) $set })
Assert-Equal 'disc 2 of a set is found as disc 2 of 2' '2 of 2' "$($setRows[0].DiscNum) of $($setRows[0].TotalDiscs)"

Write-Host "`nFormat-TrackLengthTable" -ForegroundColor Cyan
$lines = @(Format-TrackLengthTable -Rows $rows -Width 100)
Assert-Equal 'header plus one line per row' ($rows.Count + 1) $lines.Count
Assert-Equal 'no line wider than the width' 0 @($lines | Where-Object { $_.Length -gt 100 }).Count
Assert-Equal 'the match says "match"' $true ($lines[1] -match '^\s+1\s+The Drifters - Saturday Night At The Movies\s+.*\bmatch\b')
Assert-Equal 'others say how far off' $true ($lines[2] -match '\d+s off')
Assert-Equal 'narrow console still fits 60' 0 @(Format-TrackLengthTable -Rows $rows -Width 40 | Where-Object { $_.Length -gt 60 }).Count

Write-Host "`nSelect-TrackLengthMatch" -ForegroundColor Cyan
Assert-Equal 'Enter takes a matching row 1' 'Saturday Night At The Movies' (Select-TrackLengthMatch -Candidates $rows -ReadAnswer { param($p) '' } 6>$null).Album
Assert-Equal 'end of input (null) is Enter' 'Saturday Night At The Movies' (Select-TrackLengthMatch -Candidates $rows -ReadAnswer { param($p) $null } 6>$null).Album
Assert-Equal 'N means none' $true ($null -eq (Select-TrackLengthMatch -Candidates $rows -ReadAnswer { param($p) 'n' } 6>$null))
Assert-Equal 'a number picks that row' $rows[2].Album (Select-TrackLengthMatch -Candidates $rows -ReadAnswer { param($p) '3' } 6>$null).Album
$script:answers = [System.Collections.Queue]::new(@('9', 'x', '2'))
Assert-Equal 'a wrong answer asks again' $rows[1].Album (Select-TrackLengthMatch -Candidates $rows -ReadAnswer { param($p) $script:answers.Dequeue() } 6>$null).Album
$loose = @($rows | Select-Object -Skip 1)
$script:prompt = $null
Assert-Equal 'no close match: Enter means none' $true ($null -eq (Select-TrackLengthMatch -Candidates $loose -ReadAnswer { param($p) $script:prompt = $p; '' } 6>$null))
Assert-Equal '... and the prompt says so' $true ($script:prompt -match 'None of these \(Enter\)')
Assert-Equal '... but a number still picks' $loose[0].Album (Select-TrackLengthMatch -Candidates $loose -ReadAnswer { param($p) '1' } 6>$null).Album
Assert-Equal 'no candidates asks nothing' $true ($null -eq (Select-TrackLengthMatch -Candidates @() -ReadAnswer { param($p) throw 'should not be asked' }))

Write-Host "`nWiring in rip-audio.ps1" -ForegroundColor Cyan
$src = Get-Content -LiteralPath (Join-Path $root 'rip-audio.ps1') -Raw
Assert-Equal 'discovery keeps cyanrip''s offline disc read' $true ($src -match '\$result\.QueryOutput = \$id\.RawOutput')
Assert-Equal 'the search runs before the album name prompt' $true ($src.IndexOf('Select-TrackLengthMatch -Candidates $lengthMatches') -lt $src.IndexOf('Album name (required)'))
Assert-Equal 'a track-length pick rips with -N' $true ($src -match '(?s)if \(\$script:TrackLengthMatch -and -not \$skipMusicBrainz\) \{\s+\$skipMusicBrainz = \$true')

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
if ($script:Fail) { exit 1 }
