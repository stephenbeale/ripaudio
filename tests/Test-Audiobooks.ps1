# Tests for -Audiobook, -TotalDiscs, -OutputFolder and a set's second disc (2026-12-29).
# Trigger: "Teach Yourself Complete French", 8 discs, ripped from RipDisc's Music tab.
# With -Disc 2 -Unattended the "folder already exists" menu answered itself with Abort and
# the script ended with 0, so disc 2 looked finished although nothing was ripped.
# Run: powershell -NoProfile -File tests\Test-Audiobooks.ps1   (also under pwsh)

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert-Equal($Name, $Expected, $Actual) {
    if ("$Expected" -ceq "$Actual") { $script:Pass++; Write-Host "  PASS $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL $Name - expected '$Expected', got '$Actual'" -ForegroundColor Red }
}
$scriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\rip-audio.ps1')).ProviderPath
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$null, [ref]$null)
$names = 'Get-AlbumFolder', 'Get-TrackNameParts', 'Get-AudiobookTrackName', 'Test-MisnamedFolder', 'ConvertTo-CyanripValue'
foreach ($fn in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names }, $true)) {
    . ([scriptblock]::Create($fn.Extent.Text))
}

Write-Host "`nFolders" -ForegroundColor Cyan
Assert-Equal 'album' 'F:\Music\Dire Straits\Brothers in Arms' (Get-AlbumFolder -OutputDrive 'F:' -SafeArtist 'Dire Straits' -SafeAlbum 'Brothers in Arms')
Assert-Equal 'album without an artist' 'F:\Music\Now 5' (Get-AlbumFolder -OutputDrive 'F:' -SafeAlbum 'Now 5')
Assert-Equal 'disc 2 of an album' 'F:\Music\A\B\Disc 2' (Get-AlbumFolder -OutputDrive 'F:' -SafeArtist 'A' -SafeAlbum 'B' -Disc 2)
Assert-Equal 'audiobook disc' 'F:\Audiobooks\Teach Yourself\Complete French\Disc 2' (Get-AlbumFolder -OutputDrive 'F:' -SafeArtist 'Teach Yourself' -SafeAlbum 'Complete French' -Audiobook -Disc 2)
Assert-Equal 'audiobook on one disc' 'F:\Audiobooks\Complete French' (Get-AlbumFolder -OutputDrive 'F:' -SafeAlbum 'Complete French' -Audiobook)
Assert-Equal 'chosen folder' 'D:\My Music\A\B' (Get-AlbumFolder -OutputDrive 'D:' -OutputFolder 'D:\My Music\' -SafeArtist 'A' -SafeAlbum 'B')
Assert-Equal 'chosen folder is a whole drive' 'D:\A\B' (Get-AlbumFolder -OutputDrive 'D:' -OutputFolder 'D:\' -SafeArtist 'A' -SafeAlbum 'B')
Assert-Equal 'chosen folder, audiobook' 'D:\Talk\A\B\Disc 3' (Get-AlbumFolder -OutputDrive 'D:' -OutputFolder 'D:\Talk' -SafeArtist 'A' -SafeAlbum 'B' -Audiobook -Disc 3)

Write-Host "`nReading track numbers" -ForegroundColor Cyan
function Parts($n, $b) { $p = Get-TrackNameParts -BaseName $n -Book $b; if ($p) { "$($p.Disc)|$($p.Track)|$($p.Title)" } else { 'none' } }
Assert-Equal 'plain' '|1|Money for Nothing' (Parts '01 - Money for Nothing')
Assert-Equal 'bare number' '|7|' (Parts '7')
Assert-Equal 'cyanrip multi-disc' '2|5|Greetings - 1' (Parts '2.05 - Greetings - 1')
Assert-Equal 'audiobook name' '2|5|Numbers' (Parts 'French - Disc 2 - 05 - Numbers' 'French')
Assert-Equal 'audiobook name, no title' '2|5|' (Parts 'French - Disc 2 - 05' 'French')
Assert-Equal 'audiobook on one disc' '|5|Numbers' (Parts 'French - 05 - Numbers' 'French')
Assert-Equal 'a book whose name is a number' '3|5|X' (Parts '1984 - Disc 3 - 05 - X' '1984')
Assert-Equal 'not a track' 'none' (Parts 'Front')

Write-Host "`nAudiobook names" -ForegroundColor Cyan
Assert-Equal 'from a plain name' 'French - Disc 2 - 01 - Hello' (Get-AudiobookTrackName -BaseName '01 - Hello' -Book 'French' -Disc 2)
Assert-Equal 'from cyanrip''s name' 'French - Disc 2 - 01 - Hello' (Get-AudiobookTrackName -BaseName '2.1 - Hello' -Book 'French' -Disc 2)
Assert-Equal 'one disc' 'French - 12 - Hello' (Get-AudiobookTrackName -BaseName '12 - Hello' -Book 'French' -Disc 0)
Assert-Equal 'no title known' 'French - Disc 2 - 03' (Get-AudiobookTrackName -BaseName '3 - Unknown track' -Book 'French' -Disc 2)
Assert-Equal 'data error mark kept' 'French - Disc 2 - 03_DATA_ERROR' (Get-AudiobookTrackName -BaseName '03 - Unknown track_DATA_ERROR' -Book 'French' -Disc 2)
Assert-Equal 'already named: unchanged' 'French - Disc 2 - 01 - Hello' (Get-AudiobookTrackName -BaseName 'French - Disc 2 - 01 - Hello' -Book 'French' -Disc 2)
Assert-Equal 'not a track: left alone' '' (Get-AudiobookTrackName -BaseName 'Notes' -Book 'French' -Disc 2)

Write-Host "`nA folder cyanrip named differently" -ForegroundColor Cyan
Assert-Equal 'other dashes' $true (Test-MisnamedFolder -Name 'J to tha LO!' -Expected 'J to tha L-O!')
Assert-Equal 'cut off' $true (Test-MisnamedFolder -Name 'Live at the' -Expected 'Live at the Roxy')
Assert-Equal 'the folder itself' $false (Test-MisnamedFolder -Name 'Live' -Expected 'Live')
Assert-Equal 'Disc 10 is not Disc 1' $false (Test-MisnamedFolder -Name 'Disc 10' -Expected 'Disc 1')
Assert-Equal 'Disc 1 is not Disc 10' $false (Test-MisnamedFolder -Name 'Disc 1' -Expected 'Disc 10')
Assert-Equal 'another album that starts the same' $false (Test-MisnamedFolder -Name 'Complete French Conversation' -Expected 'Complete French')

Write-Host "`ncyanrip's tag list" -ForegroundColor Cyan
Assert-Equal 'plain' 'Complete French' (ConvertTo-CyanripValue 'Complete French')
Assert-Equal 'colon, equals, apostrophe, backslash' "It\'s 1-2 - a/b 3-4" (ConvertTo-CyanripValue "It's 1=2: a\b 3:4")

Write-Host "`nThe disc number" -ForegroundColor Cyan
$parameters = (Get-Command $scriptPath).Parameters
Assert-Equal 'it is -Disc, as in rip-disc.ps1' $true $parameters.ContainsKey('Disc')
Assert-Equal '-DiscNum still works' 'DiscNum' ($parameters['Disc'].Aliases -join ',')

Write-Host "`nNo rip is never reported as done" -ForegroundColor Cyan
$text = [IO.File]::ReadAllText($scriptPath)
Assert-Equal '-Unattended aborts end with 3' $true ($text -match '(?s)function Stop-Aborted.*?if \(\$Unattended\).*?exit 3')
Assert-Equal 'the only abort that ends with 0 is the one with a person there' 1 ([regex]::Matches($text, 'Aborted by user\." -ForegroundColor Yellow\r?\n\s*Enable-ConsoleClose\r?\n\s*exit 0')).Count

Write-Host "`n$script:Pass passed, $script:Fail failed"
if ($script:Fail) { exit 1 }
