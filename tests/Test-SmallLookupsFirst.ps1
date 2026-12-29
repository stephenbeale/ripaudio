# Tests that discovery in rip-audio.ps1 asks MusicBrainz the small questions first:
#   Get-DiscIdentity, Get-ReleaseDiscPosition, Get-DiscMetadata
# Run: powershell -NoProfile -File tests\Test-SmallLookupsFirst.ps1
# No drive and no network are used.

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -eq "$Actual") { $script:Pass++; Write-Host "  PASS $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $Name - expected '$Expected', got '$Actual'" -ForegroundColor Red }
}

$scriptPath = Join-Path $PSScriptRoot '..\rip-audio.ps1'
$source = Get-Content -LiteralPath $scriptPath -Raw -Encoding UTF8
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$null, [ref]$null)
$wanted = 'Split-CellText', 'Format-ReleaseTable', 'ConvertTo-PlainPunctuation', 'Group-LookalikeReleases', 'Get-DiscIdentity', 'Get-ReleaseDiscPosition', 'Get-DiscMetadata', 'Get-ReleasePickerDetails', 'Get-ReleaseDiscMedium',
    'Get-ReleaseDiscTitles', 'Get-ReleaseArtistCredit', 'ConvertFrom-CyanripArtist'
foreach ($fn in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $wanted }, $true)) {
    . ([scriptblock]::Create($fn.Extent.Text))
}
function Write-Log { param($m) }
function Show-QuestionHint { }
function cyanrip { throw 'cyanrip must not be run by these tests' }
$script:CompilationArtist = 'Various'
$script:DiscIdReleases = @{}

# An exception carrying an HTTP status, as Invoke-RestMethod throws
Add-Type -TypeDefinition 'public class FakeHttpException : System.Exception { public object Response; public FakeHttpException(int s) : base("HTTP " + s) { Response = new FakeResp { StatusCode = s }; } } public class FakeResp { public int StatusCode; }'
function New-Disc($Tracks, $Mcn) { @("Disc tracks:    $Tracks", "DiscID:         DISC1") + $(if ($Mcn) { "Disc MCN:       $Mcn" }) }
function New-Release($Id, $Artist, $Media, [switch]$Titles) {
    $r = [pscustomobject]@{ id = $Id; title = "Album $Id"; country = 'GB'; date = '1992'; media = @(foreach ($m in $Media) {
        $o = [ordered]@{ position = $m.Pos; 'track-count' = $m.Count; discs = @($m.Ids | ForEach-Object { [pscustomobject]@{ id = $_ } }) }
        if ($Titles) { $o.tracks = @(1..$m.Count | ForEach-Object { [pscustomobject]@{ title = "Song $_" } }) }
        [pscustomobject]$o }) }
    if ($Artist) { $r | Add-Member 'artist-credit' @([pscustomobject]@{ name = $Artist; joinphrase = '' }) }
    $r
}
$one = @{ Pos = 1; Count = 2; Ids = @('DISC1') }
$calls = [System.Collections.ArrayList]::new()

Write-Host "`nGet-DiscIdentity" -ForegroundColor Cyan
$ok = { param($u, $d) [void]$calls.Add($u); [pscustomobject]@{ releases = @(New-Release 'a' 'Chris Rea' $one) } }
$id = Get-DiscIdentity -CyanripOutput (New-Disc 2) -Request $ok
Assert-Equal 'found' 'found' $id.Status
Assert-Equal 'one request' 1 $calls.Count
Assert-Equal 'it is the small one (no recordings)' $true ($calls[0] -like '*discid/DISC1*' -and $calls[0] -notlike '*recordings*')
Assert-Equal 'track count from the disc' 2 $id.TrackCount
$null = Get-DiscIdentity -CyanripOutput (New-Disc 2) -Request $ok
Assert-Equal 'same disc again: answered from memory' 1 $calls.Count

$script:DiscIdReleases = @{}; $calls.Clear()
$busy = { param($u, $d) [void]$calls.Add($u); throw [FakeHttpException]::new(503) }
$id = Get-DiscIdentity -CyanripOutput (New-Disc 2 '5099750313329') -Request $busy
Assert-Equal 'busy' 'busy' $id.Status
Assert-Equal 'busy: disc ID twice, then barcode' 3 $calls.Count
Assert-Equal 'busy: never asks for recordings' 0 @($calls -like '*recordings*').Count
$calls.Clear()
$id = Get-DiscIdentity -CyanripOutput (New-Disc 2 '5099750313329') -Request $busy -Quick
Assert-Equal 'quick: a single request' 1 $calls.Count

$calls.Clear()
$missing = { param($u, $d) [void]$calls.Add($u); throw [FakeHttpException]::new(404) }
$id = Get-DiscIdentity -CyanripOutput (New-Disc 2) -Request $missing
Assert-Equal '404 is unknown, not busy' 'unknown' $id.Status
Assert-Equal '404 is not asked again' 1 $calls.Count

$plainOnly = { param($u, $d)
    if ($u -like '*artist-credits*') { throw [FakeHttpException]::new(503) }
    if ($u -like '*barcode*') { return [pscustomobject]@{ releases = @(New-Release 'z' 'Barcode Artist' $one) } }
    [pscustomobject]@{ releases = @(New-Release 'a' $null $one) } }
$id = Get-DiscIdentity -CyanripOutput (New-Disc 2 '5099750313329') -Request $plainOnly
Assert-Equal 'plain disc ID answer, artist from the barcode' 'a/Barcode Artist' "$($id.Releases[0].id)/$($id.Artist)"
Assert-Equal 'an answer without artists is not remembered' 0 $script:DiscIdReleases.Count
Assert-Equal 'no disc read' 'nodisc' (Get-DiscIdentity -CyanripOutput @('Unable to open device!') -Request $ok).Status

Write-Host "`nGet-ReleaseDiscPosition" -ForegroundColor Cyan
$set = New-Release 's' 'Bob' @(@{ Pos = 1; Count = 22; Ids = @('X') }, @{ Pos = 2; Count = 14; Ids = @('DISC1') })
$p = Get-ReleaseDiscPosition -Release $set -DiscId 'DISC1'
Assert-Equal 'disc 2 of 2 by disc ID' '2/2' "$($p.DiscNum)/$($p.TotalDiscs)"
Assert-Equal 'by track count' 1 (Get-ReleaseDiscPosition -Release $set -TrackCount 22).DiscNum
$twins = New-Release 't' 'Bob' @(@{ Pos = 1; Count = 10; Ids = @() }, @{ Pos = 2; Count = 10; Ids = @() })
Assert-Equal 'two discs with the same count: not guessed' $true ($null -eq (Get-ReleaseDiscPosition -Release $twins -TrackCount 10).DiscNum)
Assert-Equal 'no media' 0 (Get-ReleaseDiscPosition -Release ([pscustomobject]@{ media = @() })).TotalDiscs

Write-Host "`nGet-DiscMetadata" -ForegroundColor Cyan
function New-Identity($Releases, [switch]$ByBarcode, $Tracks = 2) { @{ Status = 'found'; Releases = @($Releases); ByBarcode = [bool]$ByBarcode; Artist = $null; Source = 'test'; DiscId = 'DISC1'; TrackCount = $Tracks; RawOutput = @() } }
$withNames = { param($u, $d) [pscustomobject]@{ releases = @((New-Release 'a' 'Chris Rea' $one -Titles), (New-Release 'b' 'Chris Rea' $one -Titles)) } }
function Read-Host { throw 'no question expected' }
$script:MbFullLookupFailed = $false
$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity (New-Release 'a' 'Chris Rea' $one)) -DetailsRequest $withNames 6>$null
Assert-Equal 'single release, no question' 'Chris Rea|Album a|a|1|1|' "$($m.Artist)|$($m.Album)|$($m.ReleaseId)|$($m.DiscNum)|$($m.TotalDiscs)|$($m.ReleaseChoice)"
Assert-Equal 'track names kept for the rip' 'Song 1,Song 2' ($m.Titles.Tracks -join ',')
Assert-Equal 'full lookup not marked as refused' $false $script:MbFullLookupFailed

$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity (New-Release 'a' 'Chris Rea' $one)) -DetailsRequest $busy 6>$null
Assert-Equal 'track names refused: album and release still known' 'Chris Rea|Album a|a' "$($m.Artist)|$($m.Album)|$($m.ReleaseId)"
Assert-Equal 'track names refused: the rip is told' $true $script:MbFullLookupFailed

function Read-Host { '2' }
$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity @((New-Release 'a' 'Chris Rea' $one), (New-Release 'b' 'Chris Rea' $one))) -DetailsRequest $withNames 6>$null
Assert-Equal 'picked release reaches cyanrip as -R 2' '2|b' "$($m.ReleaseChoice)|$($m.ReleaseId)"
# Look-alike releases (2026-12-05, Rod Stewart): same tracks, only the dots and the country
# differ - no question, the plain-dots release is used and its own number goes to cyanrip
function New-Lookalike($Id, $Title, $Country) { $r = New-Release $Id 'Rod Stewart' $one -Titles; $r.title = $Title; $r.country = $Country; $r }
$ellTitle = "Still the Same$([char]0x2026) Great"
$lookalikes = { param($u, $d) [pscustomobject]@{ releases = @((New-Lookalike 'x' $ellTitle 'XE'), (New-Lookalike 'g' 'Still the Same... Great' 'GB')) } }
function Read-Host { throw 'no question expected for look-alike releases' }
$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity @((New-Lookalike 'x' $ellTitle 'XE'), (New-Lookalike 'g' 'Still the Same... Great' 'GB'))) -DetailsRequest $lookalikes 6>$null
Assert-Equal 'look-alikes: no question, plain-dots release used as -R 2' '2|g|Still the Same... Great' "$($m.ReleaseChoice)|$($m.ReleaseId)|$($m.Album)"
$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity (New-Lookalike 'x' $ellTitle 'XE')) -DetailsRequest $lookalikes 6>$null
Assert-Equal 'a lone release with the ellipsis character: album in plain dots' 'Still the Same... Great' $m.Album
function Read-Host { '2' }

$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity (New-Release 'a' '[unknown]' $one)) -DetailsRequest $withNames 6>$null
Assert-Equal '[unknown] goes to Various' 'Various' $m.Artist
$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity $twins -ByBarcode -Tracks 10) 6>$null
Assert-Equal 'barcode of a set, disc unclear: album is asked for' '' $m.Album
$m = Get-DiscMetadata -DriveLetter 'D:' -Identity (New-Identity (New-Release 'a' 'Chris Rea' $one) -ByBarcode) 6>$null
Assert-Equal 'barcode match: names, but no release ID' 'Chris Rea|Album a|' "$($m.Artist)|$($m.Album)|$($m.ReleaseId)"

Write-Host "`nNo full lookup before the rip" -ForegroundColor Cyan
$infoCalls = @($source -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' -and $_ -match '(& cyanrip\s*|Arguments = "|Invoke-CyanripQuery -Arguments @\(")-I' })
Assert-Equal 'every cyanrip -I also passes -N' 0 @($infoCalls | Where-Object { $_ -notmatch '[\s"]-N\b' }).Count
Assert-Equal 'the check above looked at something' $true ($infoCalls.Count -ge 3)

Write-Host "`n$($script:Pass) passed, $($script:Fail) failed" -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
exit $script:Fail
