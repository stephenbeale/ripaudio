param(
    [Parameter(Mandatory=$true)]
    [string]$Path,

    [Parameter()]
    [string]$Artist = "",

    [Parameter()]
    [string]$Album = "",

    [Parameter()]
    [switch]$SkipRename,

    [Parameter()]
    [switch]$SkipCoverArt,

    [Parameter()]
    [switch]$Force,

    [Parameter()]
    [switch]$Recurse,

    [Parameter()]
    [switch]$DryRun,

    [Parameter()]
    [switch]$EmbedOnly,

    [Parameter()]
    [switch]$Reset,

    # Keep the album's current artist (from its tags/folder, or -Artist) instead of the
    # one the search returned - e.g. Deezer lists "Tom Jones & Jools Holland" under just
    # "Jools Holland". Track titles, album, date, genre and cover still come from the search.
    [Parameter()]
    [switch]$KeepArtist
)

# Ensure metaflac (and other external tools) output is read as UTF-8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# ========== STEP TRACKING ==========
$script:AllSteps = @(
    @{ Number = 1; Name = "Scan files"; Description = "Read existing tags and identify gaps" }
    @{ Number = 2; Name = "Search metadata"; Description = "Query MusicBrainz, iTunes, Deezer" }
    @{ Number = 3; Name = "Confirm changes"; Description = "Show comparison and get approval" }
    @{ Number = 4; Name = "Apply tags"; Description = "Write metadata to audio files" }
    @{ Number = 5; Name = "Cover art"; Description = "Download album cover art" }
    @{ Number = 6; Name = "Rename files"; Description = "Rename files to standard format" }
)
$script:CompletedSteps = @()
$script:CurrentStep = $null
$script:TotalSteps = 6
$script:LastMetaflacError = $null

function Set-CurrentStep {
    param([int]$StepNumber)
    $script:CurrentStep = $script:AllSteps | Where-Object { $_.Number -eq $StepNumber }
}

function Complete-CurrentStep {
    if ($script:CurrentStep) {
        $script:CompletedSteps += $script:CurrentStep
    }
}

function Get-RemainingSteps {
    $completedNumbers = $script:CompletedSteps | ForEach-Object { $_.Number }
    return $script:AllSteps | Where-Object { $_.Number -notin $completedNumbers }
}

function Show-StepsSummary {
    param([switch]$ShowRemaining)

    Write-Host "`n--- STEPS COMPLETED ---" -ForegroundColor Green
    if ($script:CompletedSteps.Count -eq 0) {
        Write-Host "  (none)" -ForegroundColor Gray
    } else {
        foreach ($step in $script:CompletedSteps) {
            Write-Host "  [X] Step $($step.Number)/$($script:TotalSteps): $($step.Name)" -ForegroundColor Green
        }
    }

    if ($ShowRemaining) {
        $remaining = Get-RemainingSteps
        if ($remaining.Count -gt 0) {
            Write-Host "`n--- STEPS REMAINING ---" -ForegroundColor Yellow
            foreach ($step in $remaining) {
                Write-Host "  [ ] Step $($step.Number)/$($script:TotalSteps): $($step.Name) - $($step.Description)" -ForegroundColor Yellow
            }
        }
    }
}

# ========== HELPER FUNCTIONS ==========

function Assert-MetaflacInstalled {
    if (Get-Command metaflac -ErrorAction SilentlyContinue) { return }

    # Refresh PATH from registry first — metaflac may be installed but not in this session's PATH
    $machinePath = [System.Environment]::GetEnvironmentVariable("PATH", "Machine")
    $userPath    = [System.Environment]::GetEnvironmentVariable("PATH", "User")
    $env:PATH    = "$machinePath;$userPath"
    if (Get-Command metaflac -ErrorAction SilentlyContinue) { return }

    Write-Host ""
    Write-Host "  metaflac is not installed." -ForegroundColor Yellow
    Write-Host "  It is required to read and write tags and cover art in FLAC files." -ForegroundColor Yellow
    Write-Host "  It can be installed automatically via winget (Windows Package Manager)." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Install now? [Y/N] (auto-Yes in 30s): " -NoNewline -ForegroundColor White

    $key = $null
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 30) {
        try {
            if ([Console]::KeyAvailable) { $key = [Console]::ReadKey($true); break }
        } catch [System.InvalidOperationException] {
            # Redirected console input - stop polling immediately instead of re-throwing
            # every 200ms; existing null-$key fallback below already auto-Yeses.
            break
        }
        Start-Sleep -Milliseconds 200
    }
    $sw.Stop()

    $choice = if ($key) { "$($key.KeyChar)".ToUpper() } else { $null }
    if ($null -eq $choice) { Write-Host "Y (auto)" -ForegroundColor Gray; $choice = "Y" }
    else { Write-Host $choice }

    if ($choice -eq "N") {
        Write-Host ""
        Write-Host "  To install manually, open a terminal and run:" -ForegroundColor White
        Write-Host "    winget install xiph.flac" -ForegroundColor Cyan
        Write-Host ""
        exit 1
    }

    Write-Host "  Installing FLAC tools..." -ForegroundColor Cyan
    & winget install xiph.flac --accept-source-agreements --accept-package-agreements

    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
        # -1978335189 = APPINSTALLER_ERROR_ALREADY_INSTALLED (already present, winget still exits non-zero)
        Write-Host "  Install failed (exit $LASTEXITCODE). Run manually:" -ForegroundColor Red
        Write-Host "    winget install xiph.flac" -ForegroundColor Cyan
        exit 1
    }

    # Refresh PATH from registry so metaflac is available in this session without restarting
    $machinePath = [System.Environment]::GetEnvironmentVariable("PATH", "Machine")
    $userPath    = [System.Environment]::GetEnvironmentVariable("PATH", "User")
    $env:PATH    = "$machinePath;$userPath"

    if (Get-Command metaflac -ErrorAction SilentlyContinue) {
        Write-Host "  metaflac ready." -ForegroundColor Green
        Write-Host ""
    } else {
        Write-Host "  Installed. Please close and reopen this terminal, then run the script again." -ForegroundColor Yellow
        exit 0
    }
}

# Wraps text in an OSC 8 terminal hyperlink when the host understands one. Windows
# Terminal and the VS Code terminal both do; the legacy conhost window would show the
# escape sequence as visible garbage, so this is opt-in rather than assumed.
function Format-TerminalLink {
    param([string]$Uri, [string]$Text)

    $supportsLinks = $env:WT_SESSION -or $env:TERM_PROGRAM -eq 'vscode'
    if (-not $supportsLinks) { return $Text }

    # PS 5.1 has no "`e" escape, so build ESC by code point.
    $esc = [char]27
    return "$esc]8;;$Uri$esc\$Text$esc]8;;$esc\"
}

# Pre-written "tell a friend" email for the end screen. A mailto: link opens a new
# message in the user's default email app with the subject and body filled in; they
# only add the friend's address (and their name after "All the best,").
function Get-ShareEmailUri {
    $subject = "Free audio CD ripping tool for my music library that I've been using"
    $body = ("Hey, I've been using a free tool called ripaudio to rip my music CDs to FLAC or MP3 - " +
             "it looks up the track names and cover art, and has made things much less manual and faster. " +
             "You might like to try it out here (the page explains how to set it up): " +
             "https://github.com/stephenbeale/ripaudio`r`n`r`nAll the best,`r`n")
    return "mailto:?subject=$([uri]::EscapeDataString($subject))&body=$([uri]::EscapeDataString($body))"
}

function Show-CoffeeBadge {
    # End-of-run promo box. Every section has the same shape: a 4-line ASCII icon in a
    # fixed-width left column, up to 4 lines of text on the right, a blank row between sections.
    $vt = [char]0x2551
    $w  = 68                       # inner width; the whole box is 2 + 1 + 68 + 1 = 72 columns
    $iw = 9                        # icon column width (icons are at most 8 wide)
    $tw = $w - 1 - $iw - 2         # text column width (1 left margin, 2 gap)
    $hz = [string]::new([char]0x2550, $w)
    $tl = [char]0x2554
    $tr = [char]0x2557
    $bl = [char]0x255A
    $br = [char]0x255D
    $blank = { Write-Host "  $vt" -NoNewline -ForegroundColor DarkGray; Write-Host (" " * $w) -NoNewline; Write-Host "$vt" -ForegroundColor DarkGray }
    $row = {
        param([string]$Icon, $IconColor, [string]$Text, $TextColor)
        if ($Text.Length -gt $tw) { $Text = $Text.Substring(0, $tw) }
        Write-Host "  $vt " -NoNewline -ForegroundColor DarkGray
        Write-Host $Icon.PadRight($iw + 2) -NoNewline -ForegroundColor $IconColor
        if ($Text) { Write-Host $Text.PadRight($tw) -NoNewline -ForegroundColor $TextColor }
        else       { Write-Host (" " * $tw) -NoNewline }
        Write-Host "$vt" -ForegroundColor DarkGray
    }
    $cup  = @(" ) ) )", "(_____)", "|     |", "'-----'")
    $bldg = @(" .----.", " |[][]|", " |_||_|", "/______\")
    Write-Host ""
    Write-Host "  $tl$hz$tr" -ForegroundColor DarkGray
    & $blank
    # --- coffee (top) ---
    & $row $cup[0] 'DarkYellow' "Enjoying this app?" 'White'
    & $row $cup[1] 'DarkYellow' "Consider buying me a coffee!" 'White'
    & $row $cup[2] 'DarkYellow' ">> https://buymeacoffee.com/stephenbeale" 'Yellow'
    & $row $cup[3] 'DarkYellow' "^^^ click here! ^^^" 'Cyan'
    & $blank
    # --- SiteGround ---
    & $row $bldg[0] 'DarkCyan' "I host all my sites on SiteGround - highly" 'Gray'
    & $row $bldg[1] 'DarkCyan' "recommended if you want to make a site!" 'Gray'
    & $row $bldg[2] 'DarkCyan' ">> https://siteground.com/go/steve (affiliate)" 'Yellow'
    & $row $bldg[3] 'DarkCyan' "Click to check it out and support my projects!" 'Cyan'
    & $blank
    Write-Host "  $vt " -NoNewline -ForegroundColor DarkGray; Write-Host ("More free tools by me - click a link to try one:".PadRight($w - 1)) -NoNewline -ForegroundColor White; Write-Host "$vt" -ForegroundColor DarkGray
    & $blank
    # --- other tools ---
    $icons = @{
        ripdisc   = @("  .---.", " / (o) \", " \     /", "  '---'")
        ripaudio  = @("  .---,", "  |   |", " _|  _|", "(_) (_)")
        Flyweight = @(".-----.", "|o|=|o|", "|o|=|o|", "'-----'")
    }
    foreach ($p in @(
        @("ripdisc", "Rip DVDs and Blu-rays to MP4, titles looked up", "https://github.com/stephenbeale/ripdisc"),
        @("Flyweight", "Cut, annotate and export videos,|ideal for YouTube, Shorts, TikTok", "https://github.com/stephenbeale/flyweight")
    )) {
        $ic = $icons[$p[0]]
        & $row $ic[0] 'DarkGreen' $p[0] 'Green'
        # a "|" in the one-liner splits it over two rows; the link then moves down one
        $d = @($p[1] -split '\|')
        $url = ">> " + $p[2]
        & $row $ic[1] 'DarkGreen' $d[0] 'Gray'
        if ($d.Count -gt 1) { & $row $ic[2] 'DarkGreen' $d[1] 'Gray'; & $row $ic[3] 'DarkGreen' $url 'Cyan' }
        else { & $row $ic[2] 'DarkGreen' $url 'Cyan'; & $row $ic[3] 'DarkGreen' "" 'Gray' }
        & $blank
    }
    # --- share with a friend ---
    # The mailto: link is far wider than the box, so it is shown as a short clickable
    # label (OSC 8) where the terminal supports one; elsewhere the repo URL is shown to pass on.
    $mail = @(".------.", "|\    /|", "| '--' |", "'------'")
    & $row $mail[0] 'DarkMagenta' "Know someone with a shelf of CDs?" 'White'
    & $row $mail[1] 'DarkMagenta' "Share ripaudio with a friend - the email is ready:" 'Gray'
    $linkText = ">> Email a friend about ripaudio"
    $link = Format-TerminalLink -Uri (Get-ShareEmailUri) -Text $linkText
    if ($link -ne $linkText) {
        # Pad on the visible text only: the escape codes take no columns on screen.
        Write-Host "  $vt " -NoNewline -ForegroundColor DarkGray
        Write-Host $mail[2].PadRight($iw + 2) -NoNewline -ForegroundColor DarkMagenta
        Write-Host $link -NoNewline -ForegroundColor Cyan
        Write-Host (" " * ($tw - $linkText.Length)) -NoNewline
        Write-Host "$vt" -ForegroundColor DarkGray
        & $row $mail[3] 'DarkMagenta' "^^^ Ctrl+click to open it in your email app ^^^" 'Cyan'
    } else {
        & $row $mail[2] 'DarkMagenta' ">> https://github.com/stephenbeale/ripaudio" 'Cyan'
        & $row $mail[3] 'DarkMagenta' "(send them this link)" 'Gray'
    }
    & $blank
    # --- coffee (bottom, short) ---
    & $row $cup[0] 'DarkYellow' "" 'White'
    & $row $cup[1] 'DarkYellow' "Enjoyed this? A coffee keeps the tools coming!" 'White'
    & $row $cup[2] 'DarkYellow' ">> https://buymeacoffee.com/stephenbeale" 'Yellow'
    & $row $cup[3] 'DarkYellow' "" 'White'
    & $blank
    Write-Host "  $bl$hz$br" -ForegroundColor DarkGray
    Write-Host ""
}

function Write-Log {
    param([string]$Message)
    if ($script:LogFile) {
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        $entry = "[$timestamp] $Message"
        Add-Content -LiteralPath $script:LogFile -Value $entry
    }
}

function Stop-WithError {
    param([string]$Step, [string]$Message)

    Write-Log "========== ERROR =========="
    Write-Log "Failed at: $Step"
    Write-Log "Message: $Message"

    Write-Host "`n========================================" -ForegroundColor Red
    Write-Host "FAILED!" -ForegroundColor Red
    Write-Host "========================================" -ForegroundColor Red
    Write-Host "`nError at: $Step" -ForegroundColor Red
    Write-Host "Message: $Message" -ForegroundColor Red

    Show-StepsSummary -ShowRemaining

    if ($script:LogFile) {
        Write-Host "`nLog file: $($script:LogFile)" -ForegroundColor Yellow
    }
    Write-Host "`n========================================`n" -ForegroundColor Red
    exit 1
}

# ========== CORE FUNCTIONS ==========

# Same check rip-audio.ps1 and continue-rip-audio.ps1 already use for their own resume
# detection - kept in sync with those copies rather than shared, matching this repo's
# existing convention of small per-script utility copies over a shared module.
function Test-TrackIntegrity {
    param([string]$FilePath)
    # Same check as rip-audio.ps1's Test-TrackIntegrity (PR #147): metaflac has no --test
    # option, so "metaflac --test" exited 1 for every file and this function called every
    # FLAC corrupt - search-metadata.ps1 then stopped with "No FLAC files found" on any
    # album (found 2026-11-22 on a good 19-track rip). "flac --test" decodes the audio.
    $ext = [System.IO.Path]::GetExtension($FilePath).ToLower()
    if ($ext -eq ".flac") {
        $flacExe = Get-Command flac -ErrorAction SilentlyContinue
        if ($flacExe) {
            & flac --test --totally-silent $FilePath 2>$null
            return $LASTEXITCODE -eq 0
        }
    }
    return (Get-Item -LiteralPath $FilePath).Length -gt 10240
}

function Read-ExistingTags {
    param([string]$FolderPath)

    $audioFiles = Get-ChildItem -LiteralPath $FolderPath -Filter "*.flac" -ErrorAction SilentlyContinue | Sort-Object Name
    if (-not $audioFiles -or $audioFiles.Count -eq 0) {
        return $null
    }

    # Filter out corrupt/unreadable files before counting anything - a folder can carry
    # leftover 0-byte or truncated files from an earlier interrupted/crashed rip attempt.
    # An unfiltered raw file count feeds the metadata search below (real incident: 1 real
    # track + 8 corrupt leftovers got searched as a genuine "9-track album", producing
    # garbage matches and mistagging the one real file). rip-audio.ps1's own Step 2 verify
    # already applies this same filter for exactly this reason - this brings that
    # protection to the metadata-search path too.
    $validAudioFiles = @($audioFiles | Where-Object { Test-TrackIntegrity -FilePath $_.FullName })
    $corruptFiles = @($audioFiles | Where-Object { $_.FullName -notin @($validAudioFiles | ForEach-Object { $_.FullName }) })
    if ($corruptFiles.Count -gt 0) {
        Write-Host "  Skipping $($corruptFiles.Count) corrupt/unreadable file(s) (leftover from an earlier interrupted rip?):" -ForegroundColor Yellow
        foreach ($cf in $corruptFiles) { Write-Host "    - $($cf.Name)" -ForegroundColor Yellow }
        Write-Log "Skipped $($corruptFiles.Count) corrupt file(s) in ${FolderPath}: $(($corruptFiles.Name) -join ', ')"
    }
    $audioFiles = $validAudioFiles
    if ($audioFiles.Count -eq 0) {
        return $null
    }

    $tracks = @()
    foreach ($file in $audioFiles) {
        $tagData = @{
            File = $file
            FileName = $file.Name
            Artist = ""
            Album = ""
            AlbumArtist = ""
            Title = ""
            TrackNumber = ""
            Date = ""
            Genre = ""
        }

        $metaflacPath = Get-Command metaflac -ErrorAction SilentlyContinue
        if ($metaflacPath) {
            $tagFields = @("ARTIST", "ALBUM", "ALBUMARTIST", "TITLE", "TRACKNUMBER", "DATE", "GENRE")
            foreach ($field in $tagFields) {
                $value = & metaflac --show-tag=$field $file.FullName 2>$null
                # metaflac may return multiple lines (array) — use only the first
                if ($value -is [array]) { $value = $value[0] }
                if ($value -and $value -match "^$field=(.+)$") {
                    $tagData[$field.Substring(0,1).ToUpper() + $field.Substring(1).ToLower()] = $Matches[1]
                    # Fix casing for multi-word fields
                    if ($field -eq "ALBUMARTIST") { $tagData.AlbumArtist = $Matches[1] }
                    if ($field -eq "TRACKNUMBER") { $tagData.TrackNumber = $Matches[1] }
                }
            }
        }

        $tracks += $tagData
    }

    return @(Get-TrackOrder -Tracks $tracks)
}

# Disc order of the files. TRACKNUMBER tags are used only when every file has one and no
# two are the same: 2026-11-24 every Dire Straits file was tagged 1/9 (a ripaudio bug with
# single-digit file names), sorting by that was arbitrary and each title went to the wrong
# file. Otherwise the file name's leading number, compared as a number ("2 - x" before
# "10 - x", fixes (1),(10),(2) too), then the name.
function Get-TrackOrder {
    param([object[]]$Tracks)
    $nums = @($Tracks | ForEach-Object { "$($_.TrackNumber)" -replace '/.*$', '' -replace '\D', '' })
    $usable = ($nums.Count -gt 0) -and (@($nums | Where-Object { -not $_ }).Count -eq 0) -and
        (@($nums | Sort-Object -Unique).Count -eq $nums.Count)
    if ($usable) {
        return @($Tracks | Sort-Object { [int]("$($_.TrackNumber)" -replace '/.*$', '' -replace '\D', '') })
    }
    if (@($nums | Where-Object { $_ }).Count -gt 0) {
        Write-Log "Track number tags are missing or repeated ($($nums -join ',')) - using file name order"
    }
    $nameNum = { if ("$($_.FileName)" -match '^(\d+)') { [int]$Matches[1] } elseif ("$($_.FileName)" -match '\((\d+)\)') { [int]$Matches[1] } else { 9999 } }
    return @($Tracks | Sort-Object $nameNum, FileName)
}

function Get-TrackDurations {
    param([array]$ExistingTracks)

    $durations = @()
    foreach ($track in $ExistingTracks) {
        $samples = & metaflac --show-total-samples $track.File.FullName 2>$null
        $rate = & metaflac --show-sample-rate $track.File.FullName 2>$null
        if ($samples -and $rate -and [int]$rate -gt 0) {
            $durations += [int][Math]::Round([double]$samples / [double]$rate)
        } else {
            $durations += 0
        }
    }
    return ,$durations
}

function Test-DurationMatch {
    param([array]$LocalDurations, [array]$CandidateDurations, [int]$ToleranceSec = 5)

    if (-not $LocalDurations -or -not $CandidateDurations) { return 0 }
    if ($LocalDurations.Count -ne $CandidateDurations.Count) { return 0 }

    $matched = 0
    for ($i = 0; $i -lt $LocalDurations.Count; $i++) {
        if ($LocalDurations[$i] -eq 0 -or $CandidateDurations[$i] -eq 0) { continue }
        if ([Math]::Abs($LocalDurations[$i] - $CandidateDurations[$i]) -le $ToleranceSec) {
            $matched++
        }
    }
    return $matched
}

function Search-ByDiscId {
    param([string]$DiscId, [string]$ReleaseId)

    $headers = @{
        "User-Agent" = "RipAudio/1.0 (https://github.com/stephenbeale/ripaudio)"
        "Accept" = "application/json"
    }

    # Try direct release ID first (exact match), then disc ID (may return multiple releases)
    $release = $null
    if ($ReleaseId) {
        Write-Host "    MusicBrainz: looking up release ID $ReleaseId..." -ForegroundColor Gray
        Write-Log "  MusicBrainz disc ID lookup: release=$ReleaseId"
        try {
            $url = "https://musicbrainz.org/ws/2/release/$($ReleaseId)?inc=recordings+artist-credits+release-groups&fmt=json"
            $release = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 15
            Start-Sleep -Milliseconds 1100
        } catch {
            Write-Host "    MusicBrainz: release lookup failed - $_" -ForegroundColor Yellow
            Write-Log "  MusicBrainz release lookup failed: $_"
        }
    }

    if (-not $release -and $DiscId) {
        Write-Host "    MusicBrainz: looking up disc ID $DiscId..." -ForegroundColor Gray
        Write-Log "  MusicBrainz disc ID lookup: discid=$DiscId"
        try {
            $url = "https://musicbrainz.org/ws/2/discid/$($DiscId)?inc=recordings+artist-credits&fmt=json"
            $response = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 15
            Start-Sleep -Milliseconds 1100
            if ($response.releases -and $response.releases.Count -gt 0) {
                $releaseId = $response.releases[0].id
                # Fetch full release details
                $url = "https://musicbrainz.org/ws/2/release/$($releaseId)?inc=recordings+artist-credits+release-groups&fmt=json"
                $release = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 15
                Start-Sleep -Milliseconds 1100
            }
        } catch {
            Write-Host "    MusicBrainz: disc ID lookup failed - $_" -ForegroundColor Yellow
            Write-Log "  MusicBrainz disc ID lookup failed: $_"
        }
    }

    if (-not $release) { return $null }

    $artist = if ($release.'artist-credit') {
        ($release.'artist-credit' | ForEach-Object { $_.name }) -join ""
    } else { "" }

    $tracks = @()
    if ($release.media -and $release.media[0].tracks) {
        $num = 1
        foreach ($t in $release.media[0].tracks) {
            $tArtist = if ($t.'artist-credit') {
                ($t.'artist-credit' | ForEach-Object { $_.name }) -join ""
            } else { $artist }
            $tracks += @{ Number = $num; Title = $t.title; Artist = $tArtist }
            $num++
        }
    }

    Write-Host "    MusicBrainz (disc ID): found `"$($release.title)`" by $artist" -ForegroundColor Green
    Write-Log "  MusicBrainz disc ID: found $($release.title) by $artist (ID: $($release.id))"

    # Build a merged result directly (disc ID is authoritative, no need for iTunes/Deezer)
    $result = @{
        Artist = $artist
        Album = $release.title
        AlbumArtist = $artist
        Date = if ($release.date) { $release.date.Substring(0, [Math]::Min(4, $release.date.Length)) } else { "" }
        Genre = ""
        TrackCount = if ($release.media) { ($release.media | ForEach-Object { $_.'track-count' } | Measure-Object -Sum).Sum } else { 0 }
        ReleaseId = $release.id
        Tracks = $tracks
        ArtworkUrl = "CAA:$($release.id)"
        ArtworkSource = "Cover Art Archive"
        Sources = @{ MusicBrainz = $true; iTunes = $null; Deezer = $null }
    }

    # Still try Deezer/iTunes for genre and better artwork
    $deezerResult = Search-Deezer -AlbumName $result.Album -ArtistName $result.Artist -TrackCount $result.TrackCount
    if ($deezerResult) {
        if ($deezerResult.Genre) { $result.Genre = $deezerResult.Genre }
        if ($deezerResult.ArtworkUrl) {
            $result.ArtworkUrl = $deezerResult.ArtworkUrl
            $result.ArtworkSource = "Deezer"
        }
        $result.Sources.Deezer = $deezerResult
    }

    return $result
}

function Search-Discogs {
    param([string]$AlbumName, [string]$ArtistName, [int]$TrackCount)

    $token = $env:DISCOGS_TOKEN
    if (-not $token) {
        Write-Host "    Discogs: skipped (DISCOGS_TOKEN environment variable not set)" -ForegroundColor Gray
        return $null
    }

    $headers = @{
        "User-Agent" = "RipAudio/1.0 +https://github.com/stephenbeale/ripaudio"
    }

    Write-Host "    Discogs: searching..." -ForegroundColor Gray
    Write-Log "  Discogs query: artist=$ArtistName release_title=$AlbumName"

    try {
        $encodedAlbum = [System.Web.HttpUtility]::UrlEncode($AlbumName)
        $url = "https://api.discogs.com/database/search?release_title=$encodedAlbum&type=release&per_page=5&token=$token"
        if ($ArtistName) {
            $url += "&artist=$([System.Web.HttpUtility]::UrlEncode($ArtistName))"
        }
        $response = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 15
        Start-Sleep -Milliseconds 200

        if (-not $response.results -or $response.results.Count -eq 0) {
            Write-Host "    Discogs: no results" -ForegroundColor Yellow
            return $null
        }

        # Prefer candidates whose format mentions CD (this is a CD-ripping tool), but keep
        # the full result set as a fallback pool rather than excluding others outright -
        # some genuine CD releases have inconsistent format tagging on Discogs.
        $candidates = @($response.results | Where-Object { ($_.format -join ',') -match 'CD' })
        if ($candidates.Count -eq 0) { $candidates = $response.results }

        # Discogs's search response has no track count, only the full release detail does -
        # unlike MusicBrainz/Deezer/iTunes, which all expose it (or something close) directly
        # in their search results. Fetch up to 3 candidate details specifically to check
        # this, rather than trusting search rank alone: a title/artist match with the wrong
        # track count is exactly how a partial edition (e.g. a "Part 2 only" release) gets
        # silently matched to a complete local rip - this checks for that before trusting it.
        $bestRelease = $null
        $bestTracks = @()
        foreach ($candidate in ($candidates | Select-Object -First 3)) {
            try {
                $detailUrl = "https://api.discogs.com/releases/$($candidate.id)?token=$token"
                $detail = Invoke-RestMethod -Uri $detailUrl -Headers $headers -TimeoutSec 15
                Start-Sleep -Milliseconds 200

                # type_ distinguishes real tracks from headings/index entries (e.g. a
                # vinyl side heading, or a medley's sub-part index) that Discogs includes
                # in the same tracklist array but that don't correspond to an audio file.
                $realTracks = @($detail.tracklist | Where-Object { -not $_.type_ -or $_.type_ -eq 'track' })

                if (-not $bestRelease) {
                    # keep the first candidate as a fallback even if no exact match is found
                    $bestRelease = $detail
                    $bestTracks = $realTracks
                }
                if ($TrackCount -gt 0 -and $realTracks.Count -eq $TrackCount) {
                    $bestRelease = $detail
                    $bestTracks = $realTracks
                    break
                }
            } catch {
                Write-Log "  Discogs: detail fetch failed for release $($candidate.id): $_"
            }
        }

        if (-not $bestRelease) {
            Write-Host "    Discogs: no results" -ForegroundColor Yellow
            return $null
        }

        # Discogs artist names carry a disambiguation suffix like "Artist (2)" when the
        # same name is used by multiple distinct artists in their database - strip it.
        $artistNames = if ($bestRelease.artists) {
            ($bestRelease.artists | ForEach-Object { $_.name -replace '\s*\(\d+\)$', '' }) -join ", "
        } else { "" }

        $genre = if ($bestRelease.styles -and $bestRelease.styles.Count -gt 0) { $bestRelease.styles[0] }
                 elseif ($bestRelease.genres -and $bestRelease.genres.Count -gt 0) { $bestRelease.genres[0] }
                 else { "" }

        $artworkUrl = $null
        if ($bestRelease.images -and $bestRelease.images.Count -gt 0) {
            $primary = $bestRelease.images | Where-Object { $_.type -eq 'primary' } | Select-Object -First 1
            $artworkUrl = if ($primary) { $primary.uri } else { $bestRelease.images[0].uri }
        }

        $trackNum = 1
        $tracks = $bestTracks | ForEach-Object {
            @{ Number = $trackNum; Title = $_.title; Artist = $artistNames }
            $trackNum++
        }

        $result = @{
            Source = "Discogs"
            Artist = $artistNames
            Album = $bestRelease.title
            Date = if ($bestRelease.year) { "$($bestRelease.year)" } else { "" }
            Genre = $genre
            TrackCount = $bestTracks.Count
            ArtworkUrl = $artworkUrl
            Tracks = $tracks
        }

        $trackCountOk = ($TrackCount -le 0 -or $bestTracks.Count -eq $TrackCount)
        if ($trackCountOk) {
            Write-Host "    Discogs: found `"$($result.Album)`" by $($result.Artist)" -ForegroundColor Green
            Write-Log "  Discogs: found $($result.Album) by $($result.Artist) (ID: $($bestRelease.id), tracks: $($bestTracks.Count))"
        } else {
            Write-Host "    Discogs: found `"$($result.Album)`" by $($result.Artist) - WARNING: $($bestTracks.Count) tracks vs $TrackCount local, likely a different edition" -ForegroundColor Yellow
            Write-Log "  Discogs: found $($result.Album) by $($result.Artist) (ID: $($bestRelease.id)) but track count mismatch ($($bestTracks.Count) vs $TrackCount local) - not trusted as primary source"
        }
        return $result
    } catch {
        Write-Host "    Discogs: search failed - $_" -ForegroundColor Yellow
        Write-Log "  Discogs search failed: $_"
        return $null
    }
}

function Search-MusicBrainz {
    param([string]$AlbumName, [string]$ArtistName, [int]$TrackCount, [array]$LocalDurations, [int]$DiscNumber = 0)

    $headers = @{
        "User-Agent" = "RipAudio/1.0 (https://github.com/stephenbeale/ripaudio)"
        "Accept" = "application/json"
    }

    $query = "release:`"$AlbumName`""
    if ($ArtistName) {
        $query += " AND artist:`"$ArtistName`""
    }

    Write-Host "    MusicBrainz: searching..." -ForegroundColor Gray
    Write-Log "  MusicBrainz query: $query"

    try {
        $encodedQuery = [System.Web.HttpUtility]::UrlEncode($query)
        $url = "https://musicbrainz.org/ws/2/release?query=$encodedQuery&limit=10&fmt=json"
        $response = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 15
        Start-Sleep -Milliseconds 1100  # Rate limit

        if ($response.releases -and $response.releases.Count -gt 0) {
            # Collect all releases where TOTAL track count matches OR any individual medium matches
            $candidates = @()
            if ($TrackCount -gt 0) {
                foreach ($rel in $response.releases) {
                    if ($rel.media -and $rel.media.Count -gt 0) {
                        $relTrackCount = ($rel.media | ForEach-Object { $_.'track-count' } | Measure-Object -Sum).Sum
                        if ($relTrackCount -eq $TrackCount) {
                            $candidates += $rel
                        } else {
                            # Multi-disc: check if any individual medium has the matching track count
                            foreach ($medium in $rel.media) {
                                if ($medium.'track-count' -eq $TrackCount) {
                                    $candidates += $rel
                                    break
                                }
                            }
                        }
                    }
                }
            }
            if ($candidates.Count -eq 0) {
                $candidates = @($response.releases[0])
            }

            # Helper: find the right medium index for a release
            $findMediumIndex = {
                param($fullRel)
                $idx = 0
                if ($fullRel.media.Count -gt 1) {
                    if ($DiscNumber -gt 0 -and $DiscNumber -le $fullRel.media.Count) {
                        $idx = $DiscNumber - 1
                    } else {
                        for ($mi = 0; $mi -lt $fullRel.media.Count; $mi++) {
                            if ($fullRel.media[$mi].tracks -and $fullRel.media[$mi].tracks.Count -eq $TrackCount) {
                                $idx = $mi; break
                            }
                        }
                    }
                }
                return $idx
            }

            # If we have local durations and multiple candidates, validate each by duration
            if ($LocalDurations -and $LocalDurations.Count -gt 0 -and $candidates.Count -gt 1) {
                Write-Host "    MusicBrainz: $($candidates.Count) releases match track count - checking durations..." -ForegroundColor Gray
                Write-Log "  MusicBrainz: $($candidates.Count) candidates with $TrackCount tracks, validating by duration"

                $bestRelease = $null
                $bestScore = -1
                $bestMediumIdx = 0

                foreach ($candidate in $candidates) {
                    $detailUrl = "https://musicbrainz.org/ws/2/release/$($candidate.id)?inc=recordings+artist-credits+release-groups&fmt=json"
                    $fullRel = Invoke-RestMethod -Uri $detailUrl -Headers $headers -TimeoutSec 15
                    Start-Sleep -Milliseconds 1100

                    $mediumIdx = & $findMediumIndex $fullRel

                    # Extract track durations from the matched medium (milliseconds -> seconds)
                    $mbDurations = @()
                    if ($fullRel.media -and $fullRel.media[$mediumIdx].tracks) {
                        foreach ($t in $fullRel.media[$mediumIdx].tracks) {
                            $lenMs = if ($t.length) { $t.length } elseif ($t.recording -and $t.recording.length) { $t.recording.length } else { 0 }
                            $mbDurations += [int][Math]::Round($lenMs / 1000.0)
                        }
                    }

                    $score = Test-DurationMatch -LocalDurations $LocalDurations -CandidateDurations $mbDurations
                    $artist = if ($fullRel.'artist-credit') { ($fullRel.'artist-credit' | ForEach-Object { $_.name }) -join "" } else { "" }
                    $discLabel = if ($fullRel.media.Count -gt 1) { " (disc $($mediumIdx+1)/$($fullRel.media.Count))" } else { "" }
                    Write-Host "    MusicBrainz: `"$($fullRel.title)`"$discLabel ($($candidate.id.Substring(0,8))...) - duration match: $score/$($LocalDurations.Count)" -ForegroundColor Gray
                    Write-Log "  MusicBrainz candidate: $($fullRel.title) by $artist (ID: $($candidate.id), medium $($mediumIdx+1)) - duration match $score/$($LocalDurations.Count)"

                    if ($score -gt $bestScore) {
                        $bestScore = $score
                        $bestRelease = $fullRel
                        $bestMediumIdx = $mediumIdx
                    }

                    # Perfect match - stop looking
                    if ($score -eq $LocalDurations.Count) { break }
                }

                if ($bestRelease) {
                    $bestRelease | Add-Member -NotePropertyName '_matchedMediumIndex' -NotePropertyValue $bestMediumIdx -Force
                    $artist = if ($bestRelease.'artist-credit') { ($bestRelease.'artist-credit' | ForEach-Object { $_.name }) -join "" } else { "" }
                    $discLabel = if ($bestRelease.media.Count -gt 1) { " (disc $($bestMediumIdx+1))" } else { "" }
                    Write-Host "    MusicBrainz: best match `"$($bestRelease.title)`"$discLabel by $artist (duration score: $bestScore/$($LocalDurations.Count))" -ForegroundColor Green
                    Write-Log "  MusicBrainz: selected $($bestRelease.title) by $artist (ID: $($bestRelease.id), medium $($bestMediumIdx+1)) with duration score $bestScore/$($LocalDurations.Count)"
                    return $bestRelease
                }
            }

            # Single candidate or no local durations - fetch and return
            $detailUrl = "https://musicbrainz.org/ws/2/release/$($candidates[0].id)?inc=recordings+artist-credits+release-groups&fmt=json"
            $fullRelease = Invoke-RestMethod -Uri $detailUrl -Headers $headers -TimeoutSec 15
            Start-Sleep -Milliseconds 1100

            $mediumIdx = & $findMediumIndex $fullRelease
            $fullRelease | Add-Member -NotePropertyName '_matchedMediumIndex' -NotePropertyValue $mediumIdx -Force

            $artist = if ($fullRelease.'artist-credit') {
                ($fullRelease.'artist-credit' | ForEach-Object { $_.name }) -join ""
            } else { "" }

            $discLabel = if ($fullRelease.media.Count -gt 1) { " (disc $($mediumIdx+1))" } else { "" }
            Write-Host "    MusicBrainz: found `"$($fullRelease.title)`"$discLabel by $artist" -ForegroundColor Green
            Write-Log "  MusicBrainz: found $($fullRelease.title) by $artist (ID: $($fullRelease.id), medium $($mediumIdx+1))"
            return $fullRelease
        }
    } catch {
        Write-Host "    MusicBrainz: search failed - $_" -ForegroundColor Yellow
        Write-Log "  MusicBrainz search failed: $_"
    }

    Write-Host "    MusicBrainz: no results" -ForegroundColor Yellow
    return $null
}

function Search-iTunes {
    param([string]$AlbumName, [string]$ArtistName, [int]$TrackCount)

    $query = if ($ArtistName) { "$ArtistName $AlbumName" } else { $AlbumName }
    $encoded = [System.Web.HttpUtility]::UrlEncode($query)

    Write-Host "    iTunes: searching..." -ForegroundColor Gray
    Write-Log "  iTunes query: $query"

    try {
        $url = "https://itunes.apple.com/search?term=$encoded&media=music&entity=album&limit=5"
        $response = Invoke-RestMethod -Uri $url -TimeoutSec 10

        if ($response.results -and $response.results.Count -gt 0) {
            # Prefer album with matching track count
            $bestMatch = $null
            if ($TrackCount -gt 0) {
                foreach ($album in $response.results) {
                    if ($album.trackCount -eq $TrackCount) {
                        $bestMatch = $album
                        break
                    }
                }
            }
            if (-not $bestMatch) {
                $bestMatch = $response.results[0]
            }

            # Get track listing
            $lookupUrl = "https://itunes.apple.com/lookup?id=$($bestMatch.collectionId)&entity=song"
            $trackResponse = Invoke-RestMethod -Uri $lookupUrl -TimeoutSec 10

            $tracks = @()
            if ($trackResponse.results) {
                $tracks = $trackResponse.results | Where-Object { $_.wrapperType -eq "track" } | Sort-Object trackNumber
            }

            $result = @{
                Source = "iTunes"
                Artist = $bestMatch.artistName
                Album = $bestMatch.collectionName
                Date = if ($bestMatch.releaseDate) { ($bestMatch.releaseDate).Substring(0, 4) } else { "" }
                Genre = $bestMatch.primaryGenreName
                TrackCount = $bestMatch.trackCount
                ArtworkUrl = if ($bestMatch.artworkUrl100) { $bestMatch.artworkUrl100 -replace '100x100bb', '600x600bb' } else { "" }
                Tracks = $tracks | ForEach-Object {
                    @{ Number = $_.trackNumber; Title = $_.trackName; Artist = $_.artistName }
                }
            }

            Write-Host "    iTunes: found `"$($result.Album)`" by $($result.Artist)" -ForegroundColor Green
            Write-Log "  iTunes: found $($result.Album) by $($result.Artist)"
            return $result
        }
    } catch {
        Write-Host "    iTunes: search failed - $_" -ForegroundColor Yellow
        Write-Log "  iTunes search failed: $_"
    }

    Write-Host "    iTunes: no results" -ForegroundColor Yellow
    return $null
}

function Search-Deezer {
    param([string]$AlbumName, [string]$ArtistName, [int]$TrackCount)

    $query = if ($ArtistName) { "$ArtistName $AlbumName" } else { $AlbumName }
    $encoded = [System.Web.HttpUtility]::UrlEncode($query)

    Write-Host "    Deezer: searching..." -ForegroundColor Gray
    Write-Log "  Deezer query: $query"

    try {
        $url = "https://api.deezer.com/search/album?q=$encoded"
        $response = Invoke-RestMethod -Uri $url -TimeoutSec 10

        if ($response.data -and $response.data.Count -gt 0) {
            # Prefer album with matching track count
            $bestMatch = $null
            if ($TrackCount -gt 0) {
                foreach ($album in $response.data) {
                    if ($album.nb_tracks -eq $TrackCount) {
                        $bestMatch = $album
                        break
                    }
                }
            }
            if (-not $bestMatch) {
                $bestMatch = $response.data[0]
            }

            # Get track listing from album endpoint
            $albumUrl = "https://api.deezer.com/album/$($bestMatch.id)"
            $albumDetail = Invoke-RestMethod -Uri $albumUrl -TimeoutSec 10

            $tracks = @()
            if ($albumDetail.tracks -and $albumDetail.tracks.data) {
                $trackNum = 1
                $tracks = $albumDetail.tracks.data | ForEach-Object {
                    @{ Number = $trackNum; Title = $_.title; Artist = $_.artist.name }
                    $trackNum++
                }
            }

            $coverUrl = $bestMatch.cover_xl
            if (-not $coverUrl) { $coverUrl = $bestMatch.cover_big }
            if (-not $coverUrl) { $coverUrl = $bestMatch.cover_medium }

            $result = @{
                Source = "Deezer"
                Artist = $bestMatch.artist.name
                Album = $bestMatch.title
                Date = if ($albumDetail.release_date) { ($albumDetail.release_date).Substring(0, 4) } else { "" }
                Genre = if ($albumDetail.genres -and $albumDetail.genres.data -and $albumDetail.genres.data.Count -gt 0) { $albumDetail.genres.data[0].name } else { "" }
                TrackCount = $bestMatch.nb_tracks
                ArtworkUrl = $coverUrl
                Tracks = $tracks
            }

            Write-Host "    Deezer: found `"$($result.Album)`" by $($result.Artist)" -ForegroundColor Green
            Write-Log "  Deezer: found $($result.Album) by $($result.Artist)"
            return $result
        }
    } catch {
        Write-Host "    Deezer: search failed - $_" -ForegroundColor Yellow
        Write-Log "  Deezer search failed: $_"
    }

    Write-Host "    Deezer: no results" -ForegroundColor Yellow
    return $null
}

function Search-AllSources {
    param([string]$AlbumName, [string]$ArtistName, [int]$TrackCount, [array]$LocalDurations, [int]$DiscNumber = 0)

    $discogsResult = Search-Discogs -AlbumName $AlbumName -ArtistName $ArtistName -TrackCount $TrackCount
    $mbResult = Search-MusicBrainz -AlbumName $AlbumName -ArtistName $ArtistName -TrackCount $TrackCount -LocalDurations $LocalDurations -DiscNumber $DiscNumber
    $itunesResult = Search-iTunes -AlbumName $AlbumName -ArtistName $ArtistName -TrackCount $TrackCount
    $deezerResult = Search-Deezer -AlbumName $AlbumName -ArtistName $ArtistName -TrackCount $TrackCount

    if (-not $discogsResult -and -not $mbResult -and -not $itunesResult -and -not $deezerResult) {
        return $null
    }

    # Extract MusicBrainz data into normalized form
    $mbNorm = $null
    if ($mbResult) {
        $mbArtist = if ($mbResult.'artist-credit') {
            ($mbResult.'artist-credit' | ForEach-Object { $_.name }) -join ""
        } else { "" }

        # Use the matched medium (may be disc 2, 3, etc. for multi-disc releases)
        $mediumIdx = if ($null -ne $mbResult._matchedMediumIndex) { $mbResult._matchedMediumIndex } else { 0 }

        $mbTracks = @()
        if ($mbResult.media -and $mbResult.media[$mediumIdx].tracks) {
            $num = 1
            foreach ($t in $mbResult.media[$mediumIdx].tracks) {
                $tArtist = if ($t.'artist-credit') {
                    ($t.'artist-credit' | ForEach-Object { $_.name }) -join ""
                } else { $mbArtist }
                $mbTracks += @{ Number = $num; Title = $t.title; Artist = $tArtist }
                $num++
            }
        }

        $mbNorm = @{
            Source = "MusicBrainz"
            Artist = $mbArtist
            Album = $mbResult.title
            Date = if ($mbResult.date) { $mbResult.date.Substring(0, [Math]::Min(4, $mbResult.date.Length)) } else { "" }
            Genre = ""  # MusicBrainz doesn't return genre in release endpoint
            TrackCount = if ($mbResult.media) { $mbResult.media[$mediumIdx].'track-count' } else { 0 }
            ReleaseId = $mbResult.id
            Tracks = $mbTracks
        }
    }

    # Discogs is preferred (tried and trusted first) only when its track count actually
    # matches the local rip, or TrackCount is unknown so there's nothing to check against.
    # A track-count mismatch means Discogs most likely matched a different edition (e.g. a
    # partial/abridged release) of the same title - in that case it's demoted below the
    # existing MB > Deezer > iTunes chain rather than trusted, though it's still surfaced
    # in Sources below so a human reviewing the comparison can see it was found.
    $discogsTrustworthy = $discogsResult -and ($TrackCount -le 0 -or $discogsResult.TrackCount -eq $TrackCount)

    # Merge: Artist/Album/Date/Tracks from Discogs > MB > Deezer > iTunes
    #         Genre from Discogs > Deezer > iTunes
    #         Cover art: Discogs > Deezer > iTunes > CAA
    $merged = @{
        Artist = ""
        Album = ""
        AlbumArtist = ""
        Date = ""
        Genre = ""
        TrackCount = 0
        ReleaseId = ""
        Tracks = @()
        ArtworkUrl = ""
        ArtworkSource = ""
        Sources = @{
            Discogs = $discogsResult
            MusicBrainz = $mbNorm
            iTunes = $itunesResult
            Deezer = $deezerResult
        }
    }

    # Artist (Discogs > MB > Deezer > iTunes)
    if ($discogsTrustworthy -and $discogsResult.Artist) { $merged.Artist = $discogsResult.Artist }
    elseif ($mbNorm -and $mbNorm.Artist) { $merged.Artist = $mbNorm.Artist }
    elseif ($deezerResult -and $deezerResult.Artist) { $merged.Artist = $deezerResult.Artist }
    elseif ($itunesResult -and $itunesResult.Artist) { $merged.Artist = $itunesResult.Artist }
    $merged.AlbumArtist = $merged.Artist

    # Album (Discogs > MB > Deezer > iTunes)
    if ($discogsTrustworthy -and $discogsResult.Album) { $merged.Album = $discogsResult.Album }
    elseif ($mbNorm -and $mbNorm.Album) { $merged.Album = $mbNorm.Album }
    elseif ($deezerResult -and $deezerResult.Album) { $merged.Album = $deezerResult.Album }
    elseif ($itunesResult -and $itunesResult.Album) { $merged.Album = $itunesResult.Album }

    # Date (Discogs > MB > Deezer > iTunes)
    if ($discogsTrustworthy -and $discogsResult.Date) { $merged.Date = $discogsResult.Date }
    elseif ($mbNorm -and $mbNorm.Date) { $merged.Date = $mbNorm.Date }
    elseif ($deezerResult -and $deezerResult.Date) { $merged.Date = $deezerResult.Date }
    elseif ($itunesResult -and $itunesResult.Date) { $merged.Date = $itunesResult.Date }

    # Genre (Discogs > Deezer > iTunes) - Discogs styles/genres are usually more specific
    if ($discogsTrustworthy -and $discogsResult.Genre) { $merged.Genre = $discogsResult.Genre }
    elseif ($deezerResult -and $deezerResult.Genre) { $merged.Genre = $deezerResult.Genre }
    elseif ($itunesResult -and $itunesResult.Genre) { $merged.Genre = $itunesResult.Genre }

    # Track count (Discogs > MB > Deezer > iTunes)
    if ($discogsTrustworthy -and $discogsResult.TrackCount -gt 0) { $merged.TrackCount = $discogsResult.TrackCount }
    elseif ($mbNorm -and $mbNorm.TrackCount -gt 0) { $merged.TrackCount = $mbNorm.TrackCount }
    elseif ($deezerResult -and $deezerResult.TrackCount -gt 0) { $merged.TrackCount = $deezerResult.TrackCount }
    elseif ($itunesResult -and $itunesResult.TrackCount -gt 0) { $merged.TrackCount = $itunesResult.TrackCount }

    # Release ID (MusicBrainz only - used for Cover Art Archive fallback)
    if ($mbNorm -and $mbNorm.ReleaseId) { $merged.ReleaseId = $mbNorm.ReleaseId }

    # Track titles (Discogs > MB > Deezer; iTunes doesn't reliably provide track names)
    if ($discogsTrustworthy -and $discogsResult.Tracks.Count -gt 0) { $merged.Tracks = $discogsResult.Tracks }
    elseif ($mbNorm -and $mbNorm.Tracks.Count -gt 0) { $merged.Tracks = $mbNorm.Tracks }
    elseif ($deezerResult -and $deezerResult.Tracks.Count -gt 0) { $merged.Tracks = $deezerResult.Tracks }
    elseif ($itunesResult -and $itunesResult.Tracks.Count -gt 0) { $merged.Tracks = $itunesResult.Tracks }

    # Artwork (Discogs > Deezer 1000x1000 > iTunes 600x600 > CAA)
    if ($discogsTrustworthy -and $discogsResult.ArtworkUrl) {
        $merged.ArtworkUrl = $discogsResult.ArtworkUrl
        $merged.ArtworkSource = "Discogs"
    } elseif ($deezerResult -and $deezerResult.ArtworkUrl) {
        $merged.ArtworkUrl = $deezerResult.ArtworkUrl
        $merged.ArtworkSource = "Deezer"
    } elseif ($itunesResult -and $itunesResult.ArtworkUrl) {
        $merged.ArtworkUrl = $itunesResult.ArtworkUrl
        $merged.ArtworkSource = "iTunes"
    } elseif ($mbNorm -and $mbNorm.ReleaseId) {
        $merged.ArtworkUrl = "CAA:$($mbNorm.ReleaseId)"
        $merged.ArtworkSource = "Cover Art Archive"
    }

    return $merged
}

function Show-MetadataComparison {
    param([array]$ExistingTracks, [hashtable]$Proposed)

    # Album-level comparison
    $currentArtist = ($ExistingTracks | Where-Object { $_.Artist } | Select-Object -First 1).Artist
    $currentAlbum = ($ExistingTracks | Where-Object { $_.Album } | Select-Object -First 1).Album
    $currentDate = ($ExistingTracks | Where-Object { $_.Date } | Select-Object -First 1).Date
    $currentGenre = ($ExistingTracks | Where-Object { $_.Genre } | Select-Object -First 1).Genre

    Write-Host "`n  --- Album Metadata ---" -ForegroundColor Cyan
    Write-Host ("  {0,-15} {1,-35} {2,-35}" -f "Field", "Current", "Proposed") -ForegroundColor White
    Write-Host ("  {0,-15} {1,-35} {2,-35}" -f "-----", "-------", "--------") -ForegroundColor Gray

    $fields = @(
        @{ Name = "Artist"; Current = $currentArtist; New = $Proposed.Artist }
        @{ Name = "Album"; Current = $currentAlbum; New = $Proposed.Album }
        @{ Name = "Date"; Current = $currentDate; New = $Proposed.Date }
        @{ Name = "Genre"; Current = $currentGenre; New = $Proposed.Genre }
    )

    foreach ($field in $fields) {
        $cur = if ($field.Current) { $field.Current } else { "(empty)" }
        $new = if ($field.New) { $field.New } else { "(empty)" }
        $color = if ($cur -ne $new -and $field.New) { "Yellow" } else { "Gray" }
        Write-Host ("  {0,-15} {1,-35} {2,-35}" -f $field.Name, $cur, $new) -ForegroundColor $color
    }

    # Track-level comparison
    Write-Host "`n  --- Track Listing ---" -ForegroundColor Cyan
    Write-Host ("  {0,-4} {1,-35} {2,-35}" -f "#", "Current Title", "Proposed Title") -ForegroundColor White
    Write-Host ("  {0,-4} {1,-35} {2,-35}" -f "--", "-------------", "--------------") -ForegroundColor Gray

    for ($i = 0; $i -lt $ExistingTracks.Count; $i++) {
        $existing = $ExistingTracks[$i]
        $curTitle = if ($existing.Title) { $existing.Title } else { "(empty)" }

        $newTitle = "(empty)"
        if ($Proposed.Tracks -and $i -lt $Proposed.Tracks.Count) {
            $newTitle = $Proposed.Tracks[$i].Title
        }

        $num = '{0:D2}' -f ($i + 1)
        $isGeneric = $curTitle -match '^Track \d+$' -or $curTitle -eq "(empty)"
        $color = if ($isGeneric -and $newTitle -ne "(empty)") { "Yellow" } elseif ($curTitle -ne $newTitle -and $newTitle -ne "(empty)") { "Yellow" } else { "Gray" }
        Write-Host ("  {0,-4} {1,-35} {2,-35}" -f $num, $curTitle, $newTitle) -ForegroundColor $color
    }

    # Rename preview
    if (-not $SkipRename) {
        Write-Host "`n  --- Rename Preview ---" -ForegroundColor Cyan
        Write-Host ("  {0,-40} {1,-40}" -f "Current Filename", "New Filename") -ForegroundColor White
        Write-Host ("  {0,-40} {1,-40}" -f "----------------", "------------") -ForegroundColor Gray

        for ($i = 0; $i -lt $ExistingTracks.Count; $i++) {
            $existing = $ExistingTracks[$i]
            $currentName = $existing.FileName

            $trackTitle = if ($Proposed.Tracks -and $i -lt $Proposed.Tracks.Count) { $Proposed.Tracks[$i].Title } else { $existing.Title }
            if (-not $trackTitle) { $trackTitle = "Track $($i + 1)" }

            $num = '{0:D2}' -f ($i + 1)
            $sanitizedTitle = $trackTitle -replace '[\\/:*?"<>|]', '_'
            $ext = $existing.File.Extension
            $newName = "$num - $sanitizedTitle$ext"

            $color = if ($currentName -ne $newName) { "Yellow" } else { "Gray" }
            Write-Host ("  {0,-40} {1,-40}" -f $currentName, $newName) -ForegroundColor $color
        }
    }

    # Artwork info
    if (-not $SkipCoverArt -and $Proposed.ArtworkUrl) {
        Write-Host "`n  Cover art: $($Proposed.ArtworkSource)" -ForegroundColor Cyan
    }

    # Source summary
    $sourceList = @()
    if ($Proposed.Sources.Discogs) { $sourceList += "Discogs" }
    if ($Proposed.Sources.MusicBrainz) { $sourceList += "MusicBrainz" }
    if ($Proposed.Sources.iTunes) { $sourceList += "iTunes" }
    if ($Proposed.Sources.Deezer) { $sourceList += "Deezer" }
    Write-Host "`n  Sources found: $($sourceList -join ', ')" -ForegroundColor Gray
}

function Test-ArtistMismatch {
    param([string]$ExpectedArtist, [string]$FoundArtist)
    if (-not $ExpectedArtist -or -not $FoundArtist) { return $false }
    # Compare words, not punctuation: "Tom Jones & Jools Holland", "Tom Jones and Jools
    # Holland" and MusicBrainz's "Tom Jones, Jools Holland" are the same credit (2026-11-22
    # this was flagged as a mismatch and the album skipped). Joiners (&, and, +, x, with,
    # feat/ft/featuring) and punctuation are dropped, and a leading "The" is ignored.
    $norm = {
        param($s)
        $t = " $("$s".ToLowerInvariant()) " -replace '[&+,;/]', ' ' -replace '[^\p{L}\p{Nd}\s]', ''
        $t = $t -replace '\s(and|with|feat|featuring|ft|x)\s', ' ' -replace '\s(and|with|feat|featuring|ft|x)\s', ' '
        (($t -replace '^\s*the\s+', ' ') -replace '\s+', ' ').Trim()
    }
    $e = & $norm $ExpectedArtist
    $f = & $norm $FoundArtist
    if (-not $e -or -not $f) { return $false }
    $match = ($f -like "*$e*") -or ($e -like "*$f*")
    if (-not $match) {
        # Same set of words in any order ("Jools Holland & Tom Jones")
        $ew = @($e -split ' ' | Sort-Object -Unique) -join ' '
        $fw = @($f -split ' ' | Sort-Object -Unique) -join ' '
        $match = ($ew -eq $fw)
    }
    return -not $match
}

function Set-AudioTags {
    param(
        [string]$FilePath,
        [int]$TrackNumber,
        [int]$TotalTracks,
        [string]$Title,
        [string]$Artist,
        [string]$Album,
        [string]$AlbumArtist,
        [string]$Date,
        [string]$Genre,
        [string]$ReleaseId
    )

    $metaflacPath = Get-Command metaflac -ErrorAction SilentlyContinue
    if (-not $metaflacPath) {
        return $false
    }

    # Use targeted --remove-tag, not --remove-all-tags, to preserve other metadata
    $removeArgs = @(
        "--remove-tag=ARTIST",
        "--remove-tag=ALBUM",
        "--remove-tag=ALBUMARTIST",
        "--remove-tag=TITLE",
        "--remove-tag=TRACKNUMBER",
        "--remove-tag=TRACKTOTAL",
        "--remove-tag=DATE",
        "--remove-tag=GENRE",
        "--remove-tag=MUSICBRAINZ_ALBUMID"
    )
    & metaflac @removeArgs $FilePath 2>$null

    $setArgs = @(
        "--set-tag=TITLE=$Title",
        "--set-tag=ARTIST=$Artist",
        "--set-tag=ALBUM=$Album",
        "--set-tag=ALBUMARTIST=$AlbumArtist",
        "--set-tag=TRACKNUMBER=$TrackNumber",
        "--set-tag=TRACKTOTAL=$TotalTracks"
    )

    if ($Date) { $setArgs += "--set-tag=DATE=$Date" }
    if ($Genre) { $setArgs += "--set-tag=GENRE=$Genre" }
    if ($ReleaseId) { $setArgs += "--set-tag=MUSICBRAINZ_ALBUMID=$ReleaseId" }

    & metaflac @setArgs $FilePath 2>$null
    return $LASTEXITCODE -eq 0
}

function Set-CoverArt {
    param([string]$FilePath, [string]$ImagePath)

    $metaflacPath = Get-Command metaflac -ErrorAction SilentlyContinue
    if (-not $metaflacPath) {
        $script:LastMetaflacError = "metaflac not found in PATH (install flac package)"
        Write-Log "  Set-CoverArt: metaflac not found in PATH"
        return $false
    }

    # Copy to a temp path (no spaces) before importing -- metaflac --import-picture-from=
    # can fail on Windows when the path after = contains spaces.
    $ext = [System.IO.Path]::GetExtension($ImagePath)
    $tempImg = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), "ripaudio_cover$ext")
    Copy-Item -LiteralPath $ImagePath -Destination $tempImg -Force

    if (-not (Test-Path -LiteralPath $tempImg)) {
        $script:LastMetaflacError = "temp copy failed (source: $([System.IO.Path]::GetFileName($ImagePath)))"
        Write-Log "  Set-CoverArt: temp copy failed for $([System.IO.Path]::GetFileName($FilePath))"
        return $false
    }

    # Remove existing pictures first, then import.
    # Pipe --remove stdout to Out-Null so it doesn't pollute this function's return value.
    # Use just the filename -- type defaults to 3 (Front Cover), MIME auto-detected.
    & metaflac --remove --block-type=PICTURE $FilePath 2>$null | Out-Null
    $importOutput = & metaflac "--import-picture-from=$tempImg" $FilePath 2>&1
    $exitCode = $LASTEXITCODE

    if ($exitCode -ne 0) {
        $errMsg = ($importOutput | Where-Object { "$_".Trim() }) -join " | "
        if (-not $errMsg) { $errMsg = "exit code $exitCode (no output from metaflac)" }
        Write-Log "  metaflac embed failed ($errMsg) for $([System.IO.Path]::GetFileName($FilePath))"
        $script:LastMetaflacError = $errMsg
    } else {
        Write-Log "  metaflac embed OK: $([System.IO.Path]::GetFileName($FilePath))"
    }

    Remove-Item -LiteralPath $tempImg -ErrorAction SilentlyContinue
    return $exitCode -eq 0
}

function Get-CoverArt {
    param(
        [string]$ArtworkUrl,
        [string]$ArtworkSource,
        [string]$OutputPath,
        [string]$ReleaseId
    )

    $headers = @{
        "User-Agent" = "RipAudio/1.0 (https://github.com/stephenbeale/ripaudio)"
    }

    # Deezer or iTunes direct URL
    if ($ArtworkUrl -and $ArtworkUrl -notlike "CAA:*") {
        try {
            $outputFile = Join-Path $OutputPath "Front.jpg"
            Invoke-WebRequest -Uri $ArtworkUrl -OutFile $outputFile -Headers $headers -TimeoutSec 30

            if ((Test-Path -LiteralPath $outputFile) -and (Get-Item -LiteralPath $outputFile).Length -gt 1000) {
                # Validate magic bytes -- reject HTML/redirect responses masquerading as images
                try {
                    $stream = [System.IO.File]::OpenRead($outputFile)
                    $header = New-Object byte[] 8
                    $read = $stream.Read($header, 0, 8)
                    $stream.Close()
                    $isJpeg = ($read -ge 3 -and $header[0] -eq 0xFF -and $header[1] -eq 0xD8 -and $header[2] -eq 0xFF)
                    $isPng  = ($read -ge 8 -and $header[0] -eq 0x89 -and $header[1] -eq 0x50 -and $header[2] -eq 0x4E -and $header[3] -eq 0x47)
                } catch { $isJpeg = $false; $isPng = $false }

                if ($isJpeg -or $isPng) {
                    Write-Host "    Downloaded: Front.jpg (from $ArtworkSource)" -ForegroundColor Green
                    Write-Log "  Downloaded cover art from $ArtworkSource"
                    return $outputFile
                } else {
                    Write-Host "    ${ArtworkSource}: download was not a valid image (URL may point to a webpage)" -ForegroundColor Yellow
                    Write-Log "  ${ArtworkSource} download invalid (not JPEG/PNG) -- removed"
                }
            }
            Remove-Item -LiteralPath $outputFile -ErrorAction SilentlyContinue
        } catch {
            Write-Host "    $ArtworkSource artwork failed: $_" -ForegroundColor Yellow
        }
    }

    # CAA fallback
    if ($ReleaseId) {
        try {
            $url = "https://coverartarchive.org/release/$ReleaseId"
            $response = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 15

            if ($response.images -and $response.images.Count -gt 0) {
                $frontCover = $response.images | Where-Object { $_.front -eq $true } | Select-Object -First 1
                if (-not $frontCover) { $frontCover = $response.images[0] }

                $imageUrl = $frontCover.image
                $extension = if ($imageUrl -match '\.(\w+)$') { $Matches[1] } else { "jpg" }
                $outputFile = Join-Path $OutputPath "Front.$extension"

                Invoke-WebRequest -Uri $imageUrl -OutFile $outputFile -Headers $headers -TimeoutSec 30
                if ((Test-Path -LiteralPath $outputFile) -and (Get-Item -LiteralPath $outputFile).Length -gt 1000) {
                    Write-Host "    Downloaded: Front.$extension (from Cover Art Archive)" -ForegroundColor Green
                    Write-Log "  Downloaded cover art from Cover Art Archive"
                    return $outputFile
                }
                Remove-Item -LiteralPath $outputFile -ErrorAction SilentlyContinue
            }
        } catch {
            Write-Host "    Cover Art Archive: not available" -ForegroundColor Yellow
        }
    }

    Write-Host "    No cover art found" -ForegroundColor Yellow
    return $null
}

function Rename-AudioFiles {
    param([array]$ExistingTracks, [hashtable]$Proposed)

    $renamedCount = 0

    for ($i = 0; $i -lt $ExistingTracks.Count; $i++) {
        $track = $ExistingTracks[$i]
        $file = $track.File

        $trackTitle = if ($Proposed.Tracks -and $i -lt $Proposed.Tracks.Count) { $Proposed.Tracks[$i].Title } else { $track.Title }
        if (-not $trackTitle) { $trackTitle = "Track $($i + 1)" }

        $num = '{0:D2}' -f ($i + 1)
        $sanitizedTitle = $trackTitle -replace '[\\/:*?"<>|]', '_'
        $ext = $file.Extension
        $newName = "$num - $sanitizedTitle$ext"

        if ($file.Name -ne $newName) {
            $newPath = Join-Path $file.DirectoryName $newName
            try {
                Write-Log "UNDO_RENAME|$newPath|$($file.FullName)"
                Rename-Item -LiteralPath $file.FullName -NewName $newName -ErrorAction Stop
                Write-Host "    $($file.Name) -> $newName" -ForegroundColor Gray
                Write-Log "  Renamed: $($file.Name) -> $newName"
                $renamedCount++
            } catch {
                Write-Host "    Failed to rename $($file.Name): $_" -ForegroundColor Red
                Write-Log "  ERROR renaming $($file.Name): $_"
            }
        }
    }

    return $renamedCount
}

# ========== PER-ALBUM PROCESSING FUNCTION ==========

function Reset-StepTracking {
    $script:CompletedSteps = @()
    $script:CurrentStep = $null
}

function Process-AlbumFolder {
    param(
        [string]$FolderPath,
        [string]$ArtistHint,
        [string]$AlbumHint,
        [switch]$ForceMode,
        [switch]$SkipRenameMode,
        [switch]$SkipCoverArtMode,
        [switch]$BatchMode,
        [switch]$DryRunMode,
        [switch]$EmbedOnlyMode,
        [switch]$ResetMode,
        [switch]$KeepArtistMode
    )

    # Reset step tracking for each album
    Reset-StepTracking

    $albumResult = @{
        Path = $FolderPath
        Artist = ""
        Album = ""
        Status = "failed"  # default, updated on success
        TagCount = 0
        RenameCount = 0
        EmbedCount = 0
        Error = ""
    }

    # Override step tracking for EmbedOnly/Reset modes, or restore defaults
    if ($ResetMode) {
        $script:AllSteps = @(
            @{ Number = 1; Name = "Scan files"; Description = "Read existing files" }
            @{ Number = 2; Name = "Reset metadata"; Description = "Clear tags and rename to generic format" }
        )
        $script:TotalSteps = 2
    } elseif ($EmbedOnlyMode) {
        $script:AllSteps = @(
            @{ Number = 1; Name = "Scan files"; Description = "Read existing tags and identify files" }
            @{ Number = 2; Name = "Cover art"; Description = "Find or download cover art and embed into FLAC files" }
        )
        $script:TotalSteps = 2
    } else {
        $script:AllSteps = @(
            @{ Number = 1; Name = "Scan files"; Description = "Read existing tags and identify gaps" }
            @{ Number = 2; Name = "Search metadata"; Description = "Query MusicBrainz, iTunes, Deezer" }
            @{ Number = 3; Name = "Confirm changes"; Description = "Show comparison and get approval" }
            @{ Number = 4; Name = "Apply tags"; Description = "Write metadata to audio files" }
            @{ Number = 5; Name = "Cover art"; Description = "Download album cover art" }
            @{ Number = 6; Name = "Rename files"; Description = "Rename files to standard format" }
        )
        $script:TotalSteps = 6
    }

    $folderArtist = $ArtistHint
    $folderAlbum = $AlbumHint

    # ========== STEP 1: SCAN FILES ==========
    Set-CurrentStep -StepNumber 1
    Write-Host "`n[STEP 1/$script:TotalSteps] Scanning files..." -ForegroundColor Green
    Write-Log "STEP 1/$($script:TotalSteps): Scanning files in $FolderPath"

    $existingTracks = Read-ExistingTags -FolderPath $FolderPath

    if (-not $existingTracks -or $existingTracks.Count -eq 0) {
        # search-metadata.ps1 is entirely metaflac-based and only ever sees FLAC files.
        # A folder ripped in another format (mp3/opus/aac/wav/alac) always lands here -
        # check for that case so the error says why, instead of just "No FLAC files found"
        # with no indication the folder isn't actually empty.
        $otherAudio = Get-ChildItem -Path (Join-Path $FolderPath "*") -Include "*.mp3", "*.opus", "*.m4a", "*.wav" -ErrorAction SilentlyContinue
        if ($otherAudio) {
            $msg = "No FLAC files found in: $FolderPath (found $($otherAudio.Count) non-FLAC audio file(s) - search-metadata.ps1 only supports FLAC tagging; use Mp3tag or another tool for other formats)"
        } else {
            $msg = "No FLAC files found in: $FolderPath"
        }
        if ($BatchMode) {
            Write-Host "  ERROR: $msg" -ForegroundColor Red
            Write-Log "  ERROR: $msg"
            $albumResult.Error = $msg
            return $albumResult
        }
        Stop-WithError -Step "STEP 1/$($script:TotalSteps): Scan files" -Message $msg
    }

    Write-Host "  Found $($existingTracks.Count) FLAC file(s)" -ForegroundColor White

    # Infer artist/album from tags or folder structure if not provided
    if (-not $folderArtist) {
        $tagArtist = ($existingTracks | Where-Object { $_.Artist -and $_.Artist -ne "" } | Select-Object -First 1).Artist
        if ($tagArtist) {
            $folderArtist = $tagArtist
            Write-Host "  Artist (from tags): $folderArtist" -ForegroundColor Gray
        } else {
            # Try parent folder name
            $parentPath = Split-Path -Parent $FolderPath
            $parentName = Split-Path -Leaf $parentPath
            if ($parentName -ne "Music" -and $parentName -ne "logs") {
                $folderArtist = $parentName
                Write-Host "  Artist (from folder): $folderArtist" -ForegroundColor Gray
            }
        }
    }

    if (-not $folderAlbum) {
        $tagAlbum = ($existingTracks | Where-Object { $_.Album -and $_.Album -ne "" } | Select-Object -First 1).Album
        $isGenericAlbum = $tagAlbum -and ($tagAlbum -match '^Unknown disc' -or $tagAlbum -match '^Unknown track' -or $tagAlbum -match '^Track \d+')

        # Check if tag album has any word overlap with the folder name
        $dirName = Split-Path -Leaf $FolderPath
        $isTagMismatch = $false
        if ($tagAlbum -and -not $isGenericAlbum) {
            $tagWords = ($tagAlbum -replace '[^a-zA-Z0-9\s]', ' ' -split '\s+').Where({ $_ }) |
                ForEach-Object { $_.ToLower() }
            $dirWords = ($dirName -replace '[^a-zA-Z0-9\s]', ' ' -split '\s+').Where({ $_ }) |
                ForEach-Object { $_.ToLower() }
            # Filter out trivial words (CD, Disc, numbers) from folder name for comparison
            $dirContentWords = $dirWords | Where-Object { $_ -notmatch '^(cd|disc|\d+)$' }
            if ($dirContentWords.Count -gt 0) {
                $overlap = $dirContentWords | Where-Object { $_ -in $tagWords }
                if ($overlap.Count -eq 0) {
                    $isTagMismatch = $true
                }
            }
        }

        if ($tagAlbum -and -not $isGenericAlbum -and -not $isTagMismatch) {
            $folderAlbum = $tagAlbum
            Write-Host "  Album (from tags): $folderAlbum" -ForegroundColor Gray
        } else {
            if ($isGenericAlbum) {
                Write-Host "  Album tag is generic ($tagAlbum) - using folder name instead" -ForegroundColor Yellow
            } elseif ($isTagMismatch) {
                Write-Host "  Album tag `"$tagAlbum`" does not match folder `"$dirName`" - using folder name" -ForegroundColor Yellow
            }
            $folderAlbum = $dirName
            Write-Host "  Album (from folder): $folderAlbum" -ForegroundColor Gray
        }
    }

    if (-not $EmbedOnlyMode) {
        Write-Host "  Searching for: `"$folderAlbum`"" -ForegroundColor White
        if ($folderArtist) { Write-Host "  by: `"$folderArtist`"" -ForegroundColor White }
    }

    # Check for gaps (skip display in EmbedOnly mode since we're not touching tags)
    $gapCount = 0
    foreach ($track in $existingTracks) {
        if (-not $track.Title -or $track.Title -match '^Track \d+$') { $gapCount++ }
    }
    if ($gapCount -gt 0 -and -not $EmbedOnlyMode) {
        Write-Host "  Tracks with missing/generic titles: $gapCount" -ForegroundColor Yellow
    }

    # Read track durations for duration-based release validation
    $localDurations = @()
    if (Get-Command metaflac -ErrorAction SilentlyContinue) {
        $localDurations = Get-TrackDurations -ExistingTracks $existingTracks
    }

    # Extract disc number from folder name (e.g. "CD 1", "Disc 2") for multi-disc matching
    $discNumber = 0
    $rawDirName = Split-Path -Leaf $FolderPath
    if ($rawDirName -match '(?:CD|Disc)\s*(\d+)') {
        $discNumber = [int]$Matches[1]
        if (-not $EmbedOnlyMode) {
            Write-Host "  Disc number: $discNumber (from folder name)" -ForegroundColor Gray
        }
    }

    Write-Log "  Artist: $folderArtist, Album: $folderAlbum, Tracks: $($existingTracks.Count), Gaps: $gapCount, Disc: $discNumber"

    Complete-CurrentStep

    # ========== RESET MODE ==========
    if ($ResetMode) {
        Set-CurrentStep -StepNumber 2
        Write-Host "`n[STEP 2/$script:TotalSteps] Resetting metadata..." -ForegroundColor Green
        Write-Log "STEP 2/$($script:TotalSteps): Reset metadata"

        # Derive artist and album from folder structure
        $resetArtist = $folderArtist
        if (-not $resetArtist) {
            $parentName = Split-Path -Leaf (Split-Path -Parent $FolderPath)
            if ($parentName -and $parentName -ne "Music" -and $parentName -ne "logs") {
                $resetArtist = $parentName
            }
        }
        $rawDirForReset = Split-Path -Leaf $FolderPath
        $resetAlbum = if ($AlbumHint) { $AlbumHint } else { $rawDirForReset }

        Write-Host "  Artist: $resetArtist" -ForegroundColor White
        Write-Host "  Album: $resetAlbum" -ForegroundColor White

        # Preview
        Write-Host "`n  --- Reset Preview ---" -ForegroundColor Cyan
        for ($i = 0; $i -lt $existingTracks.Count; $i++) {
            $track = $existingTracks[$i]
            $num = '{0:D2}' -f ($i + 1)
            $sanitizedArtist = $resetArtist -replace '[\\/:*?"<>|]', '_'
            $sanitizedAlbum = $resetAlbum -replace '[\\/:*?"<>|]', '_'
            $ext = $track.File.Extension
            $newName = "$num - $sanitizedArtist - $sanitizedAlbum$ext"
            Write-Host "    $($track.FileName) -> $newName" -ForegroundColor Yellow
        }
        Write-Host "  Tags: all cleared, set ARTIST=$resetArtist, ALBUM=$resetAlbum, TRACKNUMBER=N" -ForegroundColor Yellow

        if ($DryRunMode) {
            Write-Host "`n  [DRY RUN] No changes will be made." -ForegroundColor Cyan
            Write-Log "  [DRY RUN] Reset preview only"
        } elseif (-not $ForceMode -and -not $BatchMode) {
            Write-Host "`n  Reset all metadata and rename? [Y/n] (auto-Yes in 30s) " -NoNewline -ForegroundColor White
            $confirm = $null
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($sw.Elapsed.TotalSeconds -lt 30) {
                try {
                    if ([Console]::KeyAvailable) { $confirm = [Console]::ReadKey($true).KeyChar; Write-Host $confirm; break }
                } catch [System.InvalidOperationException] {
                    # Redirected console input - stop polling immediately instead of
                    # re-throwing every 200ms; existing null-$confirm fallback auto-Yeses.
                    break
                }
                Start-Sleep -Milliseconds 200
            }
            $sw.Stop()
            if ($null -eq $confirm) { Write-Host "Y (auto)" -ForegroundColor Gray }
            if ($confirm -and "$confirm".ToUpper() -eq "N") {
                Write-Host "`n  Cancelled." -ForegroundColor Yellow
                Write-Log "  Reset cancelled by user"
                $albumResult.Status = "skipped"
                $albumResult.Artist = $resetArtist
                $albumResult.Album = $resetAlbum
                return $albumResult
            }
        }

        if (-not $DryRunMode) {
            $tagCount = 0
            $renamedCount = 0

            for ($i = 0; $i -lt $existingTracks.Count; $i++) {
                $track = $existingTracks[$i]
                $filePath = $track.File.FullName
                $num = '{0:D2}' -f ($i + 1)

                # Log baseline for undo
                $bTITLE = $track.Title -replace '\|', '_'
                $bARTIST = $track.Artist -replace '\|', '_'
                $bALBUM = $track.Album -replace '\|', '_'
                $bALBUMARTIST = $track.AlbumArtist -replace '\|', '_'
                $bTRACKNUMBER = $track.TrackNumber -replace '\|', '_'
                $bDATE = $track.Date -replace '\|', '_'
                $bGENRE = $track.Genre -replace '\|', '_'
                $bTRACKTOTAL = ""
                $bMBID = ""
                $ttVal = & metaflac --show-tag=TRACKTOTAL $filePath 2>$null
                if ($ttVal -is [array]) { $ttVal = $ttVal[0] }
                if ($ttVal -match '^TRACKTOTAL=(.+)$') { $bTRACKTOTAL = $Matches[1] -replace '\|', '_' }
                $mbVal = & metaflac --show-tag=MUSICBRAINZ_ALBUMID $filePath 2>$null
                if ($mbVal -is [array]) { $mbVal = $mbVal[0] }
                if ($mbVal -match '^MUSICBRAINZ_ALBUMID=(.+)$') { $bMBID = $Matches[1] -replace '\|', '_' }
                Write-Log "UNDO_BASELINE|$filePath|TITLE=$bTITLE|ARTIST=$bARTIST|ALBUM=$bALBUM|ALBUMARTIST=$bALBUMARTIST|TRACKNUMBER=$bTRACKNUMBER|TRACKTOTAL=$bTRACKTOTAL|DATE=$bDATE|GENRE=$bGENRE|MUSICBRAINZ_ALBUMID=$bMBID"

                # Strip ALL tags, then set minimal ones
                & metaflac --remove-all-tags $filePath 2>$null
                & metaflac "--set-tag=ARTIST=$resetArtist" "--set-tag=ALBUM=$resetAlbum" "--set-tag=TITLE=$resetArtist $resetAlbum" "--set-tag=TRACKNUMBER=$($i + 1)" "--set-tag=TRACKTOTAL=$($existingTracks.Count)" $filePath 2>$null
                if ($LASTEXITCODE -eq 0) { $tagCount++ }

                # Rename
                $sanitizedArtist = $resetArtist -replace '[\\/:*?"<>|]', '_'
                $sanitizedAlbum = $resetAlbum -replace '[\\/:*?"<>|]', '_'
                $ext = $track.File.Extension
                $newName = "$num - $sanitizedArtist - $sanitizedAlbum$ext"
                if ($track.File.Name -ne $newName) {
                    $newPath = Join-Path $track.File.DirectoryName $newName
                    Write-Log "UNDO_RENAME|$newPath|$filePath"
                    try {
                        Rename-Item -LiteralPath $filePath -NewName $newName -ErrorAction Stop
                        $renamedCount++
                    } catch {
                        Write-Host "    Failed to rename $($track.FileName): $_" -ForegroundColor Red
                    }
                }
            }

            Write-Host "  Cleared and re-tagged $tagCount/$($existingTracks.Count) file(s)" -ForegroundColor Green
            Write-Host "  Renamed $renamedCount file(s)" -ForegroundColor Green
            Write-Log "  Reset: tagged $tagCount, renamed $renamedCount"

            $albumResult.TagCount = $tagCount
            $albumResult.RenameCount = $renamedCount
        }

        Complete-CurrentStep

        $albumResult.Artist = $resetArtist
        $albumResult.Album = $resetAlbum
        $albumResult.Status = "success"
        return $albumResult
    }

    # ========== EMBED ONLY MODE ==========
    if ($EmbedOnlyMode) {
        Set-CurrentStep -StepNumber 2
        Write-Host "`n[STEP 2/$script:TotalSteps] Cover art..." -ForegroundColor Green
        Write-Log "STEP 2/$($script:TotalSteps): Cover art (embed only)"

        # Check for existing art files
        $existingArt = Get-ChildItem -LiteralPath $FolderPath -File -ErrorAction SilentlyContinue |
            Where-Object { $_.BaseName -in @('Front', 'Cover', 'Folder') }
        $imageFile = $null

        if ($existingArt) {
            $imageFile = $existingArt[0].FullName
            Write-Host "    Found: $($existingArt[0].Name)" -ForegroundColor Gray
            Write-Log "  Found existing art: $($existingArt[0].Name)"
        } else {
            # No art on disk -- search metadata sources for artwork URL, then download
            Write-Host "    No cover art on disk, searching online..." -ForegroundColor Yellow
            Write-Log "  No cover art on disk, searching online"

            $merged = Search-AllSources -AlbumName $folderAlbum -ArtistName $folderArtist -TrackCount $existingTracks.Count -LocalDurations $localDurations -DiscNumber $discNumber

            # Check if search result matches -- auto-proceed on match, prompt on mismatch
            $artworkValid = $false
            if ($merged -and $merged.ArtworkUrl) {
                $foundArtist = $merged.Artist
                $foundAlbum = $merged.Album

                # Case-insensitive partial match on both artist and album
                $artistOk = (-not $folderArtist) -or (-not $foundArtist) -or
                    ($foundArtist -like "*$folderArtist*") -or ($folderArtist -like "*$foundArtist*")
                $albumOk = (-not $folderAlbum) -or (-not $foundAlbum) -or
                    ($foundAlbum -like "*$folderAlbum*") -or ($folderAlbum -like "*$foundAlbum*")

                # Leading-word prefix overlap: handles folder names where punctuation splits a
                # longer title (e.g. "The Best Of-Once in a Lifetime" vs "The Best of Talking Heads").
                # Treated as a soft match — always prompts, even in batch mode.
                $prefixOnlyMatch = $false
                if (-not $albumOk -and $folderAlbum -and $foundAlbum) {
                    $folderWords = ($folderAlbum -replace '[^a-zA-Z0-9\s]', ' ' -split '\s+').Where({ $_ }) |
                        ForEach-Object { $_.ToLower() }
                    $foundWords  = ($foundAlbum  -replace '[^a-zA-Z0-9\s]', ' ' -split '\s+').Where({ $_ }) |
                        ForEach-Object { $_.ToLower() }
                    $prefixMatch = 0
                    $minLen = [Math]::Min($folderWords.Count, $foundWords.Count)
                    for ($i = 0; $i -lt $minLen; $i++) {
                        if ($folderWords[$i] -eq $foundWords[$i]) { $prefixMatch++ } else { break }
                    }
                    if ($prefixMatch -ge 2) {
                        $albumOk = $true
                        $prefixOnlyMatch = $true
                    }
                }

                if ($artistOk -and $albumOk -and -not $prefixOnlyMatch) {
                    # Strong match -- auto-proceed
                    Write-Host "    Matched: `"$foundAlbum`" by `"$foundArtist`" ($($merged.ArtworkSource))" -ForegroundColor Green
                    Write-Log "  Matched: `"$foundAlbum`" by `"$foundArtist`" ($($merged.ArtworkSource))"
                    $artworkValid = $true
                } else {
                    # Soft match (prefix only) or mismatch -- always prompt
                    if ($artistOk -and $prefixOnlyMatch) {
                        Write-Host "    Partial match: `"$foundAlbum`" by `"$foundArtist`" ($($merged.ArtworkSource))" -ForegroundColor Yellow
                    } else {
                        Write-Host "    No exact match. Best result: `"$foundAlbum`" by `"$foundArtist`" ($($merged.ArtworkSource))" -ForegroundColor Yellow
                    }
                    if ($BatchMode -and -not ($artistOk -and $prefixOnlyMatch)) {
                        Write-Host "    Skipping -- cannot confirm in batch mode" -ForegroundColor Yellow
                        Write-Log "  No match: expected `"$folderAlbum`" by `"$folderArtist`", got `"$foundAlbum`" by `"$foundArtist`" -- auto-skipped (batch)"
                    } elseif ($DryRunMode) {
                        Write-Host "    [DRY RUN] Would prompt to confirm" -ForegroundColor Cyan
                    } else {
                        # Show the artwork URL so the user can preview before deciding
                        $previewUrl = $merged.ArtworkUrl
                        if ($previewUrl -like "CAA:*") {
                            $previewUrl = "https://coverartarchive.org/release/$($previewUrl.Substring(4))"
                        }
                        Write-Host "    Artwork: $previewUrl" -ForegroundColor Gray
                        $artworkDecided = $false
                        while (-not $artworkDecided) {
                            Write-Host "    [Y]es / [N]o / [O]pen in browser / [C]ustom URL (auto-No in 30s): " -NoNewline -ForegroundColor White
                            $artKey = $null
                            $sw = [System.Diagnostics.Stopwatch]::StartNew()
                            while ($sw.Elapsed.TotalSeconds -lt 30) {
                                try {
                                    if ([Console]::KeyAvailable) {
                                        $artKey = [Console]::ReadKey($true)
                                        break
                                    }
                                } catch [System.InvalidOperationException] {
                                    # Redirected console input - stop polling immediately
                                    # instead of re-throwing every 200ms; existing
                                    # null-$artKey fallback below already auto-declines.
                                    break
                                }
                                Start-Sleep -Milliseconds 200
                            }
                            $sw.Stop()
                            $artConfirm = if ($artKey) { "$($artKey.KeyChar)".ToUpper() } else { $null }
                            if ($null -eq $artConfirm) {
                                Write-Host "N (auto)" -ForegroundColor Gray
                                Write-Host "    Skipped" -ForegroundColor Yellow
                                Write-Log "  No match: `"$foundAlbum`" by `"$foundArtist`" -- auto-skipped (timeout)"
                                $artworkDecided = $true
                            } elseif ($artConfirm -eq "Y") {
                                Write-Host "Y" -ForegroundColor Green
                                $artworkValid = $true
                                Write-Log "  User approved artwork: `"$foundAlbum`" by `"$foundArtist`""
                                $artworkDecided = $true
                            } elseif ($artConfirm -eq "O") {
                                Write-Host "O" -ForegroundColor Cyan
                                Write-Host "    Opening in browser..." -ForegroundColor Cyan
                                Start-Process $previewUrl
                            } elseif ($artConfirm -eq "C") {
                                Write-Host "C"
                                $customUrl = Read-Host "    Enter custom artwork URL"
                                if ($customUrl -and $customUrl.Trim()) {
                                    $merged.ArtworkUrl = $customUrl.Trim()
                                    $merged.ArtworkSource = "custom"
                                    $artworkValid = $true
                                    Write-Log "  User provided custom artwork URL: $($customUrl.Trim())"
                                } else {
                                    Write-Host "    No URL entered, skipping" -ForegroundColor Yellow
                                    Write-Log "  User provided no custom URL -- skipped"
                                }
                                $artworkDecided = $true
                            } else {
                                Write-Host "N" -ForegroundColor Yellow
                                Write-Host "    Skipped" -ForegroundColor Yellow
                                Write-Log "  No match: `"$foundAlbum`" by `"$foundArtist`" -- user skipped"
                                $artworkDecided = $true
                            }
                        }
                    }
                }
            }

            if ($artworkValid) {
                if ($DryRunMode) {
                    Write-Host "    [DRY RUN] Would download cover art from $($merged.ArtworkSource)" -ForegroundColor Cyan
                    Write-Log "  [DRY RUN] Would download cover art from $($merged.ArtworkSource)"
                } else {
                    $artFile = Get-CoverArt -ArtworkUrl $merged.ArtworkUrl -ArtworkSource $merged.ArtworkSource `
                        -OutputPath $FolderPath -ReleaseId $merged.ReleaseId
                    if ($artFile) { $imageFile = $artFile }
                }
            } else {
                Write-Host "    No cover art found from any source" -ForegroundColor Yellow
                Write-Log "  No cover art found from any source"
            }
        }

        # Embed into FLAC files
        if ($DryRunMode) {
            if ($imageFile -or ($existingArt)) {
                if ($imageFile) { $artName = Split-Path -Leaf $imageFile } else { $artName = $existingArt[0].Name }
                Write-Host "    [DRY RUN] Would embed $artName in $($existingTracks.Count) file(s)" -ForegroundColor Cyan
                Write-Log "  [DRY RUN] Would embed cover art in $($existingTracks.Count) files"
                $albumResult.EmbedCount = $existingTracks.Count
            } else {
                Write-Host "    [DRY RUN] No cover art available to embed" -ForegroundColor Cyan
                Write-Log "  [DRY RUN] No cover art available"
            }
        } elseif ($imageFile) {
            $embedCount = 0
            $script:LastMetaflacError = $null
            foreach ($track in $existingTracks) {
                if (Set-CoverArt -FilePath $track.File.FullName -ImagePath $imageFile) {
                    $embedCount++
                }
            }
            if ($embedCount -eq $existingTracks.Count) {
                Write-Host "    Embedded cover art in $embedCount/$($existingTracks.Count) file(s)" -ForegroundColor Green
            } else {
                Write-Host "    Embedded cover art in $embedCount/$($existingTracks.Count) file(s)" -ForegroundColor Yellow
                if ($script:LastMetaflacError) {
                    Write-Host "    metaflac error: $($script:LastMetaflacError)" -ForegroundColor Red
                    Write-Host "    (check log for per-file details: $($script:LogFile))" -ForegroundColor Gray
                } else {
                    Write-Host "    (no error captured -- check log: $($script:LogFile))" -ForegroundColor Gray
                }
            }
            Write-Log "  Embedded cover art in $embedCount files"
            $albumResult.EmbedCount = $embedCount
        } else {
            Write-Host "    No cover art available to embed" -ForegroundColor Yellow
            Write-Log "  No cover art available to embed"
        }

        Complete-CurrentStep

        $albumResult.Artist = $folderArtist
        $albumResult.Album = $folderAlbum
        if ($albumResult.EmbedCount -gt 0) {
            $albumResult.Status = "success"
        } else {
            $albumResult.Status = "skipped"
        }

        return $albumResult
    }

    # ========== STEP 2: SEARCH METADATA ==========
    Set-CurrentStep -StepNumber 2
    Write-Host "`n[STEP 2/$script:TotalSteps] Searching metadata sources..." -ForegroundColor Green
    Write-Log "STEP 2/$($script:TotalSteps): Searching metadata sources"

    # Check for .discid file first (single source of truth from rip-audio.ps1)
    $merged = $null
    $discIdFile = Join-Path $FolderPath ".discid"
    if (Test-Path -LiteralPath $discIdFile) {
        $discIdContent = Get-Content -LiteralPath $discIdFile -Encoding UTF8
        $fileDiscId = $null
        $fileReleaseId = $null
        foreach ($line in $discIdContent) {
            if ($line -match '^DISCID=(.+)$') { $fileDiscId = $Matches[1] }
            if ($line -match '^RELEASEID=(.+)$') { $fileReleaseId = $Matches[1] }
        }
        if ($fileDiscId -or $fileReleaseId) {
            Write-Host "  Found .discid file - using disc ID for exact lookup" -ForegroundColor Cyan
            Write-Log "  Found .discid file: discid=$fileDiscId, releaseid=$fileReleaseId"
            $merged = Search-ByDiscId -DiscId $fileDiscId -ReleaseId $fileReleaseId
        }
    }

    # Fall back to text search if no disc ID or disc ID lookup failed
    if (-not $merged) {
        $merged = Search-AllSources -AlbumName $folderAlbum -ArtistName $folderArtist -TrackCount $existingTracks.Count -LocalDurations $localDurations -DiscNumber $discNumber
    }

    # Retry with disc suffix stripped (e.g. "Singles Collection CD 1" -> "Singles Collection")
    # Triggers on no results OR artist mismatch (wrong album matched due to generic name)
    $needsRetry = (-not $merged) -or
        ($merged -and $folderArtist -and (Test-ArtistMismatch -ExpectedArtist $folderArtist -FoundArtist $merged.Artist))
    if ($needsRetry) {
        $strippedAlbum = $folderAlbum -replace '\s*[-]?\s*\(?\s*(?:CD|Disc)\s*\d+\s*\)?\s*$', ''
        if ($strippedAlbum -and $strippedAlbum -ne $folderAlbum) {
            $reason = if (-not $merged) { "No results" } else { "Artist mismatch ($($merged.Artist))" }
            Write-Host "  $reason for `"$folderAlbum`" - retrying as `"$strippedAlbum`"..." -ForegroundColor Yellow
            Write-Log "  Retry: $reason - stripped disc suffix `"$folderAlbum`" -> `"$strippedAlbum`""
            $retryResult = Search-AllSources -AlbumName $strippedAlbum -ArtistName $folderArtist -TrackCount $existingTracks.Count -LocalDurations $localDurations -DiscNumber $discNumber
            if ($retryResult) {
                # Only use retry result if it's a better artist match (or original had no result)
                if (-not $merged -or -not (Test-ArtistMismatch -ExpectedArtist $folderArtist -FoundArtist $retryResult.Artist)) {
                    $merged = $retryResult
                }
            }
        }
    }

    # Final retry: if album came from tags and still no good match, try the raw folder directory name
    # Tags may have a different/misspelled album name (e.g. "Singles Collections" vs folder "Singles Collection")
    $stillBad = (-not $merged) -or
        ($merged -and $folderArtist -and (Test-ArtistMismatch -ExpectedArtist $folderArtist -FoundArtist $merged.Artist))
    if ($stillBad) {
        $rawDirName = Split-Path -Leaf $FolderPath
        $strippedDir = $rawDirName -replace '\s*[-]?\s*\(?\s*(?:CD|Disc)\s*\d+\s*\)?\s*$', ''
        if ($strippedDir -and $strippedDir -ne $folderAlbum -and $strippedDir -ne ($folderAlbum -replace '\s*[-]?\s*\(?\s*(?:CD|Disc)\s*\d+\s*\)?\s*$', '')) {
            Write-Host "  Retrying with folder name `"$strippedDir`"..." -ForegroundColor Yellow
            Write-Log "  Retry: using folder directory name `"$strippedDir`" instead of tag album `"$folderAlbum`""
            $dirResult = Search-AllSources -AlbumName $strippedDir -ArtistName $folderArtist -TrackCount $existingTracks.Count -LocalDurations $localDurations -DiscNumber $discNumber
            if ($dirResult) {
                if (-not $merged -or -not (Test-ArtistMismatch -ExpectedArtist $folderArtist -FoundArtist $dirResult.Artist)) {
                    $merged = $dirResult
                }
            }
        }
    }

    if (-not $merged) {
        $msg = "No results found from any source for `"$folderAlbum`" by `"$folderArtist`""
        if ($BatchMode) {
            Write-Host "  ERROR: $msg" -ForegroundColor Red
            Write-Log "  ERROR: $msg"
            $albumResult.Error = $msg
            $albumResult.Artist = $folderArtist
            $albumResult.Album = $folderAlbum
            return $albumResult
        }
        Stop-WithError -Step "STEP 2/$($script:TotalSteps): Search metadata" -Message $msg
    }

    Write-Host "`n  Merged result: `"$($merged.Album)`" by $($merged.Artist)" -ForegroundColor Green
    if ($merged.Date) { Write-Host "  Year: $($merged.Date)" -ForegroundColor Gray }
    if ($merged.Genre) { Write-Host "  Genre: $($merged.Genre)" -ForegroundColor Gray }
    Write-Host "  Tracks: $($merged.Tracks.Count)" -ForegroundColor Gray

    # Artist mismatch guard
    if (Test-ArtistMismatch -ExpectedArtist $folderArtist -FoundArtist $merged.Artist) {
        $mismatchMsg = "Artist mismatch: folder has `"$folderArtist`" but search returned `"$($merged.Artist)`""
        Write-Host "`n  WARNING: $mismatchMsg" -ForegroundColor Red
        Write-Log "  WARNING: $mismatchMsg"

        if ($BatchMode) {
            # Auto-skip in batch mode - never apply wrong artist's metadata
            Write-Host "  Skipping album (artist mismatch in batch mode)" -ForegroundColor Yellow
            Write-Log "  SKIPPED: artist mismatch (batch mode)"
            $albumResult.Status = "skipped"
            $albumResult.Error = $mismatchMsg
            $albumResult.Artist = $folderArtist
            $albumResult.Album = $folderAlbum
            return $albumResult
        } else {
            # Interactive mode - require explicit confirmation, default No
            Write-Host "  Apply anyway? [y/N] " -NoNewline -ForegroundColor White
            try {
                $key = [Console]::ReadKey($true)
                Write-Host $key.KeyChar
            } catch [System.InvalidOperationException] {
                # Console input is redirected (e.g. running non-interactively) - there is
                # no way to read a real answer. This prompt already fails safe by design
                # (declines unless the key is explicitly "Y"), so a $null KeyChar here
                # already declines correctly - this catch exists to avoid printing a raw
                # exception/stack trace to the console for what is, functionally, a
                # legitimate "no answer available" case, not to change the outcome.
                Write-Host "(no interactive console - treating as No)" -ForegroundColor Yellow
                $key = [PSCustomObject]@{ KeyChar = $null }
            }
            if ("$($key.KeyChar)".ToUpper() -ne "Y") {
                Write-Host "  Skipped by user." -ForegroundColor Yellow
                Write-Log "  SKIPPED: artist mismatch (user declined)"
                $albumResult.Status = "skipped"
                $albumResult.Artist = $folderArtist
                $albumResult.Album = $folderAlbum
                return $albumResult
            }
            Write-Log "  User confirmed artist mismatch override"
        }
    }

    # -KeepArtist: the album's current artist wins over the search's. Applied after the
    # mismatch guard, so a search that found a different artist's album is still caught.
    $sourceAlbumArtist = $merged.Artist
    if ($KeepArtistMode -and $folderArtist) {
        $merged.Artist = $folderArtist
        $merged.AlbumArtist = $folderArtist
        Write-Host "  Keeping the current artist: $folderArtist (search said $sourceAlbumArtist)" -ForegroundColor Cyan
        Write-Log "  -KeepArtist: artist kept as '$folderArtist' (search returned '$sourceAlbumArtist')"
    }

    Complete-CurrentStep

    # ========== STEP 3: CONFIRM CHANGES ==========
    Set-CurrentStep -StepNumber 3
    Write-Host "`n[STEP 3/$script:TotalSteps] Review proposed changes..." -ForegroundColor Green
    Write-Log "STEP 3/$($script:TotalSteps): Showing comparison"

    Show-MetadataComparison -ExistingTracks $existingTracks -Proposed $merged

    if ($DryRunMode) {
        Write-Host "`n  [DRY RUN] No changes will be made." -ForegroundColor Cyan
    } elseif (-not $ForceMode) {
        Write-Host ""
        Write-Host "  Apply these changes? [Y/n] (auto-Yes in 30s) " -NoNewline -ForegroundColor White
        $confirm = $null
        $timeout = 30
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        while ($stopwatch.Elapsed.TotalSeconds -lt $timeout) {
            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                $confirm = $key.KeyChar
                Write-Host $confirm
                break
            }
            Start-Sleep -Milliseconds 200
        }
        $stopwatch.Stop()
        if ($null -eq $confirm) {
            Write-Host "Y (auto)" -ForegroundColor Gray
        }
        if ($confirm -and "$confirm".ToUpper() -eq "N") {
            Write-Host "`n  Cancelled by user." -ForegroundColor Yellow
            Write-Log "User cancelled"
            $albumResult.Artist = $merged.Artist
            $albumResult.Album = $merged.Album
            $albumResult.Status = "skipped"
            return $albumResult
        }
    }

    Complete-CurrentStep

    # ========== STEP 4: APPLY TAGS ==========
    Set-CurrentStep -StepNumber 4

    $tagCount = 0
    if ($DryRunMode) {
        Write-Host "`n[STEP 4/$script:TotalSteps] Applying tags (dry run)..." -ForegroundColor Green
        Write-Log "STEP 4/$($script:TotalSteps): Applying tags (dry run)"
        $tagCount = $existingTracks.Count
        Write-Host "  [DRY RUN] Would tag $tagCount file(s)" -ForegroundColor Cyan
        Write-Log "  [DRY RUN] Would tag $tagCount files"
    } else {
        Write-Host "`n[STEP 4/$script:TotalSteps] Applying tags..." -ForegroundColor Green
        Write-Log "STEP 4/$($script:TotalSteps): Applying tags"

        # Log baseline tags for undo support
        foreach ($track in $existingTracks) {
            $bTITLE = $track.Title -replace '\|', '_'
            $bARTIST = $track.Artist -replace '\|', '_'
            $bALBUM = $track.Album -replace '\|', '_'
            $bALBUMARTIST = $track.AlbumArtist -replace '\|', '_'
            $bTRACKNUMBER = $track.TrackNumber -replace '\|', '_'
            $bDATE = $track.Date -replace '\|', '_'
            $bGENRE = $track.Genre -replace '\|', '_'
            # Read TRACKTOTAL and MUSICBRAINZ_ALBUMID directly since they're not in $track
            $bTRACKTOTAL = ""
            $bMBID = ""
            if (Get-Command metaflac -ErrorAction SilentlyContinue) {
                $ttVal = & metaflac --show-tag=TRACKTOTAL $track.File.FullName 2>$null
                if ($ttVal -match '^TRACKTOTAL=(.+)$') { $bTRACKTOTAL = $Matches[1] -replace '\|', '_' }
                $mbVal = & metaflac --show-tag=MUSICBRAINZ_ALBUMID $track.File.FullName 2>$null
                if ($mbVal -match '^MUSICBRAINZ_ALBUMID=(.+)$') { $bMBID = $Matches[1] -replace '\|', '_' }
            }
            Write-Log "UNDO_BASELINE|$($track.File.FullName)|TITLE=$bTITLE|ARTIST=$bARTIST|ALBUM=$bALBUM|ALBUMARTIST=$bALBUMARTIST|TRACKNUMBER=$bTRACKNUMBER|TRACKTOTAL=$bTRACKTOTAL|DATE=$bDATE|GENRE=$bGENRE|MUSICBRAINZ_ALBUMID=$bMBID"
        }

        for ($i = 0; $i -lt $existingTracks.Count; $i++) {
            $track = $existingTracks[$i]
            $trackTitle = if ($merged.Tracks -and $i -lt $merged.Tracks.Count) { $merged.Tracks[$i].Title } else { $track.Title }
            if (-not $trackTitle) { $trackTitle = "Track $($i + 1)" }

            $trackArtist = $merged.Artist
            # With -KeepArtist, a per-track artist is only used when it is really that track's own
            # (e.g. a featured guest), not the source's album artist repeated on every track
            if ($merged.Tracks -and $i -lt $merged.Tracks.Count -and $merged.Tracks[$i].Artist -and
                (-not $KeepArtistMode -or $merged.Tracks[$i].Artist -ne $sourceAlbumArtist)) {
                $trackArtist = $merged.Tracks[$i].Artist
            }

            $tagged = Set-AudioTags -FilePath $track.File.FullName `
                -TrackNumber ($i + 1) -TotalTracks $existingTracks.Count `
                -Title $trackTitle -Artist $trackArtist `
                -Album $merged.Album -AlbumArtist $merged.Artist `
                -Date $merged.Date -Genre $merged.Genre `
                -ReleaseId $merged.ReleaseId

            if ($tagged) {
                $tagCount++
            }
        }

        Write-Host "  Tagged $tagCount/$($existingTracks.Count) file(s)" -ForegroundColor Green
        Write-Log "  Tagged $tagCount files"
    }

    Complete-CurrentStep

    # ========== STEP 5: COVER ART ==========
    Set-CurrentStep -StepNumber 5

    if ($SkipCoverArtMode) {
        Write-Host "`n[STEP 5/$script:TotalSteps] Cover art (skipped)" -ForegroundColor Yellow
        Write-Log "STEP 5/$($script:TotalSteps): Cover art skipped"
    } elseif ($DryRunMode) {
        Write-Host "`n[STEP 5/$script:TotalSteps] Cover art (dry run)..." -ForegroundColor Green
        Write-Log "STEP 5/$($script:TotalSteps): Cover art (dry run)"

        $existingArt = Get-ChildItem -LiteralPath $FolderPath -File -ErrorAction SilentlyContinue |
            Where-Object { $_.BaseName -in @('Front', 'Cover', 'Folder') }
        if ($existingArt) {
            Write-Host "  [DRY RUN] Cover art already exists: $($existingArt[0].Name)" -ForegroundColor Cyan
            Write-Log "  [DRY RUN] Cover art already exists"
            Write-Host "  [DRY RUN] Would embed cover art in $($existingTracks.Count) file(s)" -ForegroundColor Cyan
            Write-Log "  [DRY RUN] Would embed cover art in $($existingTracks.Count) files"
        } elseif ($merged.ArtworkUrl) {
            Write-Host "  [DRY RUN] Would download cover art from $($merged.ArtworkSource)" -ForegroundColor Cyan
            Write-Log "  [DRY RUN] Would download cover art from $($merged.ArtworkSource)"
            Write-Host "  [DRY RUN] Would embed cover art in $($existingTracks.Count) file(s)" -ForegroundColor Cyan
            Write-Log "  [DRY RUN] Would embed cover art in $($existingTracks.Count) files"
        } else {
            Write-Host "  [DRY RUN] No cover art available" -ForegroundColor Cyan
            Write-Log "  [DRY RUN] No cover art available"
        }
    } else {
        Write-Host "`n[STEP 5/$script:TotalSteps] Downloading cover art..." -ForegroundColor Green
        Write-Log "STEP 5/$($script:TotalSteps): Downloading cover art"

        # Check if art already exists
        $existingArt = Get-ChildItem -LiteralPath $FolderPath -File -ErrorAction SilentlyContinue |
            Where-Object { $_.BaseName -in @('Front', 'Cover', 'Folder') }
        if ($existingArt -and -not $ForceMode) {
            Write-Host "    Cover art already exists: $($existingArt[0].Name)" -ForegroundColor Gray
            Write-Log "  Cover art already exists"
        } else {
            $hadExistingArt = [bool]$existingArt
            $artFile = Get-CoverArt -ArtworkUrl $merged.ArtworkUrl -ArtworkSource $merged.ArtworkSource `
                -OutputPath $FolderPath -ReleaseId $merged.ReleaseId
            if ($artFile) {
                Write-Log "UNDO_COVER_ART|$FolderPath|$artFile|$hadExistingArt"
            } else {
                Write-Log "  No cover art downloaded"
            }
        }

        # Embed cover art into FLAC files
        $imageFile = $artFile
        if (-not $imageFile) {
            $existingArt = Get-ChildItem -LiteralPath $FolderPath -File -ErrorAction SilentlyContinue |
            Where-Object { $_.BaseName -in @('Front', 'Cover', 'Folder') }
            if ($existingArt) { $imageFile = $existingArt[0].FullName }
        }
        if ($imageFile) {
            $embedCount = 0
            foreach ($track in $existingTracks) {
                if (Set-CoverArt -FilePath $track.File.FullName -ImagePath $imageFile) {
                    $embedCount++
                }
            }
            Write-Host "    Embedded cover art in $embedCount/$($existingTracks.Count) file(s)" -ForegroundColor Green
            Write-Log "  Embedded cover art in $embedCount files"
        }
    }

    Complete-CurrentStep

    # ========== STEP 6: RENAME FILES ==========
    Set-CurrentStep -StepNumber 6

    $renamedCount = 0
    if ($SkipRenameMode) {
        Write-Host "`n[STEP 6/$script:TotalSteps] Rename files (skipped)" -ForegroundColor Yellow
        Write-Log "STEP 6/$($script:TotalSteps): Rename skipped"
    } elseif ($DryRunMode) {
        Write-Host "`n[STEP 6/$script:TotalSteps] Rename files (dry run)..." -ForegroundColor Green
        Write-Log "STEP 6/$($script:TotalSteps): Rename files (dry run)"

        for ($i = 0; $i -lt $existingTracks.Count; $i++) {
            $track = $existingTracks[$i]
            $file = $track.File

            $trackTitle = if ($merged.Tracks -and $i -lt $merged.Tracks.Count) { $merged.Tracks[$i].Title } else { $track.Title }
            if (-not $trackTitle) { $trackTitle = "Track $($i + 1)" }

            $num = '{0:D2}' -f ($i + 1)
            $sanitizedTitle = $trackTitle -replace '[\\/:*?"<>|]', '_'
            $ext = $file.Extension
            $newName = "$num - $sanitizedTitle$ext"

            if ($file.Name -ne $newName) {
                Write-Host "    $($file.Name) -> $newName" -ForegroundColor Cyan
                $renamedCount++
            }
        }

        if ($renamedCount -gt 0) {
            Write-Host "  [DRY RUN] Would rename $renamedCount file(s)" -ForegroundColor Cyan
        } else {
            Write-Host "  [DRY RUN] No files would need renaming" -ForegroundColor Cyan
        }
        Write-Log "  [DRY RUN] Would rename $renamedCount files"
    } else {
        Write-Host "`n[STEP 6/$script:TotalSteps] Renaming files..." -ForegroundColor Green
        Write-Log "STEP 6/$($script:TotalSteps): Renaming files"

        $renamedCount = Rename-AudioFiles -ExistingTracks $existingTracks -Proposed $merged

        if ($renamedCount -gt 0) {
            Write-Host "  Renamed $renamedCount file(s)" -ForegroundColor Green
        } else {
            Write-Host "  No files needed renaming" -ForegroundColor Gray
        }
        Write-Log "  Renamed $renamedCount files"
    }

    Complete-CurrentStep

    $albumResult.Artist = $merged.Artist
    $albumResult.Album = $merged.Album
    $albumResult.Status = "success"
    $albumResult.TagCount = $tagCount
    $albumResult.RenameCount = $renamedCount

    return $albumResult
}

# ========== MAIN SCRIPT ==========

# Load System.Web for URL encoding
Add-Type -AssemblyName System.Web

if ($Reset) {
    $bannerText = "Reset Metadata to Generic"
} elseif ($EmbedOnly) {
    $bannerText = "Embed Cover Art"
} else {
    $bannerText = "Search & Apply Audio Metadata"
}
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host $bannerText -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# Validate path
if (-not (Test-Path -LiteralPath $Path)) {
    Write-Host "`nError: Path not found: $Path" -ForegroundColor Red
    exit 1
}

# Ensure metaflac is installed (required for all tag and cover art operations)
Assert-MetaflacInstalled

# Warn if -Artist or -Album used with -Recurse (each folder infers its own)
if ($Recurse -and ($Artist -or $Album)) {
    Write-Host "`nWarning: -Artist and -Album hints are ignored in -Recurse mode (each folder infers its own)" -ForegroundColor Yellow
}

# Setup logging
$logDir = "C:\Music\logs"
if (!(Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logTimestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$script:LogFile = Join-Path $logDir "search-metadata_${logTimestamp}.log"

Write-Log "========== SEARCH METADATA SESSION STARTED =========="
Write-Log "Path: $Path"
Write-Log "Artist hint: $Artist"
Write-Log "Album hint: $Album"
Write-Log "SkipRename: $SkipRename"
Write-Log "SkipCoverArt: $SkipCoverArt"
Write-Log "Force: $Force"
Write-Log "Recurse: $Recurse"
Write-Log "DryRun: $DryRun"
Write-Log "EmbedOnly: $EmbedOnly"
Write-Log "Reset: $Reset"

# Window title
$host.UI.RawUI.WindowTitle = "search-metadata - $Path"

if ($Recurse) {
    # ========== RECURSE MODE ==========
    Write-Host "`nRecurse mode: scanning for album folders under $Path" -ForegroundColor Cyan
    Write-Log "Recurse mode: scanning for album folders"

    # Find all directories containing at least one FLAC file
    $albumFolders = @()
    $allFlacFiles = Get-ChildItem -LiteralPath $Path -Filter "*.flac" -Recurse -ErrorAction SilentlyContinue
    if ($allFlacFiles) {
        $albumFolders = $allFlacFiles | ForEach-Object { $_.DirectoryName } | Sort-Object -Unique
    }

    if ($albumFolders.Count -eq 0) {
        Write-Host "`nNo FLAC files found under: $Path" -ForegroundColor Red
        Write-Log "No FLAC files found under $Path"
        exit 1
    }

    Write-Host "  Found $($albumFolders.Count) album folder(s):" -ForegroundColor White
    foreach ($folder in $albumFolders) {
        $relPath = $folder.Substring($Path.Length).TrimStart('\', '/')
        if (-not $relPath) { $relPath = "." }
        $flacCount = (Get-ChildItem -LiteralPath $folder -Filter "*.flac" -ErrorAction SilentlyContinue).Count
        Write-Host "    $relPath ($flacCount files)" -ForegroundColor Gray
    }
    Write-Log "Found $($albumFolders.Count) album folders"

    # Process each folder
    $batchResults = @()
    $albumNum = 0

    foreach ($folder in $albumFolders) {
        $albumNum++
        $relPath = $folder.Substring($Path.Length).TrimStart('\', '/')
        if (-not $relPath) { $relPath = "." }

        Write-Host "`n========================================" -ForegroundColor Cyan
        Write-Host "Album $albumNum/$($albumFolders.Count): $relPath" -ForegroundColor Cyan
        Write-Host "========================================" -ForegroundColor Cyan
        Write-Log "========== Album $albumNum/$($albumFolders.Count): $relPath =========="

        $host.UI.RawUI.WindowTitle = "search-metadata [$albumNum/$($albumFolders.Count)] $relPath"

        try {
            $result = Process-AlbumFolder -FolderPath $folder `
                -ForceMode:$true -SkipRenameMode:$SkipRename -SkipCoverArtMode:$SkipCoverArt `
                -BatchMode -DryRunMode:$DryRun -EmbedOnlyMode:$EmbedOnly -ResetMode:$Reset -KeepArtistMode:$KeepArtist

            $batchResults += $result

            if ($result.Status -eq "success") {
                Write-Host "`n  Done: $($result.Artist) - $($result.Album)" -ForegroundColor Green
            } elseif ($result.Status -eq "skipped") {
                Write-Host "`n  Skipped: $relPath" -ForegroundColor Yellow
            } else {
                Write-Host "`n  Failed: $relPath - $($result.Error)" -ForegroundColor Red
            }
        } catch {
            Write-Host "`n  Failed: $relPath - $_" -ForegroundColor Red
            Write-Log "  ERROR processing $relPath`: $_"
            $batchResults += @{
                Path = $folder
                Artist = ""
                Album = $relPath
                Status = "failed"
                TagCount = 0
                RenameCount = 0
                EmbedCount = 0
                Error = "$_"
            }
        }
    }

    # ========== BATCH SUMMARY ==========
    $successCount = @($batchResults | Where-Object { $_.Status -eq "success" }).Count
    $failedCount = @($batchResults | Where-Object { $_.Status -eq "failed" }).Count
    $skippedCount = @($batchResults | Where-Object { $_.Status -eq "skipped" }).Count
    $totalTagged = ($batchResults | ForEach-Object { $_.TagCount } | Measure-Object -Sum).Sum
    $totalRenamed = ($batchResults | ForEach-Object { $_.RenameCount } | Measure-Object -Sum).Sum
    $totalEmbedded = ($batchResults | ForEach-Object { $_.EmbedCount } | Measure-Object -Sum).Sum

    $dryRunLabel = if ($DryRun) { "[DRY RUN] " } else { "" }

    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "${dryRunLabel}BATCH COMPLETE!" -ForegroundColor Green
    Write-Host "========================================" -ForegroundColor Cyan

    Write-Host "`n--- ${dryRunLabel}BATCH SUMMARY ---" -ForegroundColor Cyan
    Write-Host "  Albums processed: $($albumFolders.Count)" -ForegroundColor White
    if ($EmbedOnly) {
        Write-Host "  Embedded: $successCount" -ForegroundColor Green
    } else {
        Write-Host "  Successful: $successCount" -ForegroundColor Green
    }
    if ($failedCount -gt 0) {
        Write-Host "  Failed: $failedCount" -ForegroundColor Red
    }
    if ($skippedCount -gt 0) {
        Write-Host "  Skipped: $skippedCount" -ForegroundColor Yellow
    }
    if ($EmbedOnly) {
        Write-Host "  Total files embedded: $totalEmbedded" -ForegroundColor White
    } else {
        Write-Host "  Total files tagged: $totalTagged" -ForegroundColor White
        if (-not $SkipRename) {
            Write-Host "  Total files renamed: $totalRenamed" -ForegroundColor White
        }
    }

    # Per-album breakdown
    if ($batchResults.Count -gt 1) {
        Write-Host "`n--- PER-ALBUM RESULTS ---" -ForegroundColor Cyan
        foreach ($r in $batchResults) {
            $relPath = $r.Path.Substring($Path.Length).TrimStart('\', '/')
            if (-not $relPath) { $relPath = "." }
            $statusColor = switch ($r.Status) { "success" { "Green" } "skipped" { "Yellow" } default { "Red" } }
            $statusIcon = switch ($r.Status) { "success" { "[OK]" } "skipped" { "[--]" } default { "[!!]" } }
            $label = if ($r.Artist -and $r.Album) { "$($r.Artist) - $($r.Album)" } else { $relPath }
            Write-Host "  $statusIcon $label" -ForegroundColor $statusColor
            if ($r.Error) {
                Write-Host "       $($r.Error)" -ForegroundColor Red
            }
        }
    }

    Write-Host "`n  Log file: $($script:LogFile)" -ForegroundColor White
    Write-Host "`n========================================`n" -ForegroundColor Cyan

    Show-CoffeeBadge

    $host.UI.RawUI.WindowTitle = "search-metadata - BATCH DONE ($successCount/$($albumFolders.Count))"

    Write-Log "========== BATCH COMPLETE =========="
    Write-Log "Albums: $($albumFolders.Count), Success: $successCount, Failed: $failedCount, Skipped: $skippedCount"
    if ($EmbedOnly) {
        Write-Log "Total embedded: $totalEmbedded"
    } else {
        Write-Log "Total tagged: $totalTagged, Total renamed: $totalRenamed"
    }

} else {
    # ========== SINGLE FOLDER MODE ==========
    $result = Process-AlbumFolder -FolderPath $Path `
        -ArtistHint $Artist -AlbumHint $Album `
        -ForceMode:$Force -SkipRenameMode:$SkipRename -SkipCoverArtMode:$SkipCoverArt `
        -DryRunMode:$DryRun -EmbedOnlyMode:$EmbedOnly -ResetMode:$Reset -KeepArtistMode:$KeepArtist

    # ========== SUMMARY ==========
    $dryRunLabel = if ($DryRun) { "[DRY RUN] " } else { "" }

    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "${dryRunLabel}COMPLETE!" -ForegroundColor Green
    Write-Host "========================================" -ForegroundColor Cyan

    Write-Host "`n--- ${dryRunLabel}SUMMARY ---" -ForegroundColor Cyan
    Write-Host "  Album: $($result.Album)" -ForegroundColor White
    Write-Host "  Artist: $($result.Artist)" -ForegroundColor White
    if ($EmbedOnly) {
        Write-Host "  Files embedded: $($result.EmbedCount)" -ForegroundColor White
    } else {
        Write-Host "  Files tagged: $($result.TagCount)" -ForegroundColor White
        if (-not $SkipRename) {
            Write-Host "  Files renamed: $($result.RenameCount)" -ForegroundColor White
        }
    }
    Write-Host "  Path: $Path" -ForegroundColor White
    Write-Host "  Log file: $($script:LogFile)" -ForegroundColor White

    Show-StepsSummary

    Write-Host "`n========================================`n" -ForegroundColor Cyan

    Show-CoffeeBadge

    $host.UI.RawUI.WindowTitle = "search-metadata - DONE"

    Write-Log "========== SESSION COMPLETE =========="
    Write-Log "Album: $($result.Album) by $($result.Artist)"
    if ($EmbedOnly) {
        Write-Log "Files embedded: $($result.EmbedCount)"
    } else {
        Write-Log "Files tagged: $($result.TagCount)"
        if (-not $SkipRename) { Write-Log "Files renamed: $($result.RenameCount)" }
    }

    # Open the folder in Explorer
    Invoke-Item $Path
}
