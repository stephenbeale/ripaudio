param(
    [Parameter(Mandatory=$true)]
    [string]$Path,

    [Parameter()]
    [string]$OutputPath = "C:\Music\needs-update",

    [Parameter()]
    [switch]$ReportOnly
)

# Ensure metaflac (and other external tools) output is read as UTF-8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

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
        if ([Console]::KeyAvailable) { $key = [Console]::ReadKey($true); break }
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
        Write-Host "  Install failed (exit $LASTEXITCODE). Run manually:" -ForegroundColor Red
        Write-Host "    winget install xiph.flac" -ForegroundColor Cyan
        exit 1
    }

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

function Write-Log {
    param([string]$Message)
    if ($script:LogFile) {
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        $entry = "[$timestamp] $Message"
        Add-Content -LiteralPath $script:LogFile -Value $entry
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

    if ($script:LogFile) {
        Write-Host "`nLog file: $($script:LogFile)" -ForegroundColor Yellow
    }
    Write-Host "`n========================================`n" -ForegroundColor Red
    exit 1
}

function Read-TimedConfirmation {
    param([string]$Prompt, [int]$TimeoutSeconds = 30)

    Write-Host ""
    Write-Host "  $Prompt " -NoNewline -ForegroundColor White
    $confirm = $null
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($stopwatch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        try {
            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                $confirm = $key.KeyChar
                Write-Host $confirm
                break
            }
        } catch [System.InvalidOperationException] {
            # Redirected console input - stop polling immediately instead of re-throwing
            # every 200ms; the caller's null-$confirm fallback already handles this.
            break
        }
        Start-Sleep -Milliseconds 200
    }
    $stopwatch.Stop()
    if ($null -eq $confirm) {
        Write-Host "Y (auto)" -ForegroundColor Gray
    }
    if ($confirm -and "$confirm".ToUpper() -eq "N") {
        return $false
    }
    return $true
}

function Read-ExistingTags {
    param([string]$FolderPath)

    $audioFiles = Get-ChildItem -LiteralPath $FolderPath -Filter "*.flac" -ErrorAction SilentlyContinue | Sort-Object Name
    if (-not $audioFiles -or $audioFiles.Count -eq 0) {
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

    return $tracks
}

# ========== MAIN SCRIPT ==========

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "Audit Audio Metadata" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# Validate path
if (-not (Test-Path -LiteralPath $Path)) {
    Write-Host "`nError: Path not found: $Path" -ForegroundColor Red
    exit 1
}

# Ensure metaflac is installed (required for all tag and cover art operations)
Assert-MetaflacInstalled

# Setup logging
$logDir = "C:\Music\logs"
if (!(Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logTimestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$script:LogFile = Join-Path $logDir "audit-metadata_${logTimestamp}.log"

Write-Log "========== AUDIT METADATA SESSION STARTED =========="
Write-Log "Path: $Path"
Write-Log "OutputPath: $OutputPath"
Write-Log "ReportOnly: $ReportOnly"

# Window title
$host.UI.RawUI.WindowTitle = "audit-metadata - $Path"

# ========== STEP 1: DISCOVER ALBUM FOLDERS ==========
Write-Host "`n[STEP 1/4] Discovering album folders..." -ForegroundColor Green
Write-Log "STEP 1/4: Discovering album folders"

$allFlacFiles = Get-ChildItem -LiteralPath $Path -Filter "*.flac" -Recurse -ErrorAction SilentlyContinue
$albumFolders = @()
if ($allFlacFiles) {
    $albumFolders = $allFlacFiles | ForEach-Object { $_.DirectoryName } | Sort-Object -Unique
}

# Filter out logs folder and the output staging directory
$normalizedOutputPath = if ($OutputPath) { (Resolve-Path $OutputPath -ErrorAction SilentlyContinue).Path } else { $null }
$albumFolders = $albumFolders | Where-Object {
    $folder = $_
    # Skip logs folder
    if ($folder -match '\\logs(\\|$)') { return $false }
    # Skip the staging output directory
    if ($normalizedOutputPath -and $folder.StartsWith($normalizedOutputPath, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    # Skip needs-update folder even if OutputPath doesn't resolve yet
    if ($folder -match '\\needs-update(\\|$)') { return $false }
    return $true
}

if ($albumFolders.Count -eq 0) {
    Stop-WithError -Step "STEP 1/4: Discover albums" -Message "No FLAC files found under: $Path"
}

Write-Host "  Found $($albumFolders.Count) album folder(s)" -ForegroundColor White
Write-Log "Found $($albumFolders.Count) album folders"

foreach ($folder in $albumFolders) {
    $relPath = $folder.Substring($Path.Length).TrimStart('\', '/')
    if (-not $relPath) { $relPath = "." }
    $flacCount = (Get-ChildItem -LiteralPath $folder -Filter "*.flac" -ErrorAction SilentlyContinue).Count
    Write-Host "    $relPath ($flacCount files)" -ForegroundColor Gray
}

# ========== STEP 2: AUDIT EACH FOLDER ==========
Write-Host "`n[STEP 2/4] Auditing metadata..." -ForegroundColor Green
Write-Log "STEP 2/4: Auditing metadata"

$auditResults = @()
$folderNum = 0

foreach ($folder in $albumFolders) {
    $folderNum++
    $relPath = $folder.Substring($Path.Length).TrimStart('\', '/')
    if (-not $relPath) { $relPath = "." }

    $host.UI.RawUI.WindowTitle = "audit-metadata [$folderNum/$($albumFolders.Count)] $relPath"

    $tracks = Read-ExistingTags -FolderPath $folder
    if (-not $tracks -or $tracks.Count -eq 0) { continue }

    $issues = @()

    # Check 1: Track titles - flag if any track has generic/empty title
    $genericTitleCount = 0
    foreach ($track in $tracks) {
        if (-not $track.Title -or $track.Title -eq "" -or $track.Title -match '^Unknown track$' -or $track.Title -match '^Track \d+$') {
            $genericTitleCount++
        }
    }
    if ($genericTitleCount -gt 0) {
        $issues += "Missing track titles ($genericTitleCount/$($tracks.Count))"
    }

    # Check 2: Album-level tags - flag if Artist, Album, Date, or Genre are empty across all tracks
    $hasArtist = ($tracks | Where-Object { $_.Artist -and $_.Artist -ne "" }).Count -gt 0
    $hasAlbum = ($tracks | Where-Object { $_.Album -and $_.Album -ne "" }).Count -gt 0
    $hasDate = ($tracks | Where-Object { $_.Date -and $_.Date -ne "" }).Count -gt 0
    $hasGenre = ($tracks | Where-Object { $_.Genre -and $_.Genre -ne "" }).Count -gt 0

    if (-not $hasArtist) { $issues += "Missing artist" }
    if (-not $hasAlbum) { $issues += "Missing album" }
    if (-not $hasDate) { $issues += "Missing date" }
    if (-not $hasGenre) { $issues += "Missing genre" }

    # Check 3: Cover art - flag if no Front.*, Cover.*, or Folder.* exists
    $coverArt = Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -in @('Front', 'Cover', 'Folder') }
    if (-not $coverArt -or $coverArt.Count -eq 0) {
        $issues += "No cover art"
    }

    $needsUpdate = $issues.Count -gt 0

    $result = @{
        Path = $folder
        RelPath = $relPath
        TrackCount = $tracks.Count
        Issues = $issues
        NeedsUpdate = $needsUpdate
    }
    $auditResults += $result

    # Display per-album status
    if ($needsUpdate) {
        Write-Host "  [!!] $relPath ($($tracks.Count) tracks)" -ForegroundColor Yellow
        foreach ($issue in $issues) {
            Write-Host "       - $issue" -ForegroundColor Yellow
        }
    } else {
        Write-Host "  [OK] $relPath ($($tracks.Count) tracks)" -ForegroundColor Green
    }

    Write-Log "${relPath}: $(if ($needsUpdate) { 'FLAGGED' } else { 'OK' }) - $($issues -join ', ')"
}

# ========== STEP 3: COPY OR REPORT ==========
$flaggedResults = $auditResults | Where-Object { $_.NeedsUpdate }
$okCount = ($auditResults | Where-Object { -not $_.NeedsUpdate }).Count

if ($ReportOnly) {
    Write-Host "`n[STEP 3/4] Report (no copies)" -ForegroundColor Green
    Write-Log "STEP 3/4: Report only mode"

    # Write CSV report
    $csvPath = Join-Path $logDir "audit-metadata_${logTimestamp}.csv"
    $csvLines = @("Path,RelPath,TrackCount,Issues,NeedsUpdate")
    foreach ($r in $auditResults) {
        $issueStr = ($r.Issues -join "; ") -replace ',', ';'
        $csvLines += "`"$($r.Path)`",`"$($r.RelPath)`",$($r.TrackCount),`"$issueStr`",$($r.NeedsUpdate)"
    }
    $csvLines | Out-File -FilePath $csvPath -Encoding UTF8
    Write-Host "  CSV report: $csvPath" -ForegroundColor White
    Write-Log "CSV report written to $csvPath"
} else {
    if ($flaggedResults.Count -eq 0) {
        Write-Host "`n[STEP 3/4] No albums need updating - nothing to copy" -ForegroundColor Green
        Write-Log "STEP 3/4: No albums flagged - nothing to copy"
    } else {
        # Prompt before copying
        $copyConfirm = Read-TimedConfirmation -Prompt "$($flaggedResults.Count) albums flagged. Copy to staging? [Y/n] (auto-Yes in 30s)"
        Write-Log "Copy prompt: $(if ($copyConfirm) { 'Yes' } else { 'No' })"

        if (-not $copyConfirm) {
            Write-Host "`n  Stopped by user after audit." -ForegroundColor Yellow
            Write-Log "User declined copy - stopping after audit"
        } else {
            Write-Host "`n[STEP 3/4] Copying flagged albums to staging..." -ForegroundColor Green
            Write-Log "STEP 3/4: Copying flagged albums"

            if (!(Test-Path -LiteralPath $OutputPath)) { New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null }

            $copiedCount = 0
            foreach ($r in $flaggedResults) {
                # Preserve Artist\Album structure
                $destPath = Join-Path $OutputPath $r.RelPath

                try {
                    if (Test-Path -LiteralPath $destPath) {
                        Write-Host "  [--] $($r.RelPath) (already in staging)" -ForegroundColor Gray
                        Write-Log "Skipped copy (already exists): $($r.RelPath)"
                    } else {
                        $destParent = Split-Path -Parent $destPath
                        if (!(Test-Path -LiteralPath $destParent)) { New-Item -ItemType Directory -Path $destParent -Force | Out-Null }
                        Copy-Item -LiteralPath $r.Path -Destination $destPath -Recurse -ErrorAction Stop
                        Write-Host "  [>>] $($r.RelPath)" -ForegroundColor Cyan
                        Write-Log "Copied: $($r.RelPath) -> $destPath"
                        $copiedCount++
                    }
                } catch {
                    Write-Host "  [!!] Failed to copy $($r.RelPath): $_" -ForegroundColor Red
                    Write-Log "ERROR copying $($r.RelPath): $_"
                }
            }

            Write-Host "`n  Copied $copiedCount album(s) to $OutputPath" -ForegroundColor White
            Write-Log "Copied $copiedCount albums to $OutputPath"

            # ========== STEP 4: PROCESS FLAGGED ALBUMS ==========
            $processConfirm = Read-TimedConfirmation -Prompt "Search & apply metadata to $($flaggedResults.Count) flagged albums? [Y/n] (auto-Yes in 30s)"
            Write-Log "Process prompt: $(if ($processConfirm) { 'Yes' } else { 'No' })"

            $processExitCode = $null
            if (-not $processConfirm) {
                Write-Host "`n  Stopped by user after copy." -ForegroundColor Yellow
                Write-Log "User declined processing - stopping after copy"
            } else {
                Write-Host "`n[STEP 4/4] Processing flagged albums with search-metadata..." -ForegroundColor Green
                Write-Log "STEP 4/4: Processing flagged albums"

                $searchScript = Join-Path $PSScriptRoot "search-metadata.ps1"
                if (-not (Test-Path -LiteralPath $searchScript)) {
                    Write-Host "  ERROR: search-metadata.ps1 not found at $searchScript" -ForegroundColor Red
                    Write-Log "ERROR: search-metadata.ps1 not found at $searchScript"
                    $processExitCode = 1
                } else {
                    Write-Host "  Running: search-metadata.ps1 -Path `"$OutputPath`" -Recurse" -ForegroundColor Gray
                    Write-Log "Running: $searchScript -Path `"$OutputPath`" -Recurse"

                    # Quote paths: Start-Process joins -ArgumentList on spaces, so an
                    # unquoted path with spaces is split into positional parameters.
                    $proc = Start-Process powershell.exe -ArgumentList @(
                        "-NoProfile", "-ExecutionPolicy", "Bypass",
                        "-File", "`"$($searchScript.TrimEnd('\'))`"",
                        "-Path", "`"$($OutputPath.TrimEnd('\'))`"", "-Recurse"
                    ) -Wait -PassThru -NoNewWindow

                    $processExitCode = $proc.ExitCode
                    Write-Log "search-metadata.ps1 exited with code $processExitCode"

                    if ($processExitCode -eq 0) {
                        Write-Host "`n  search-metadata completed successfully" -ForegroundColor Green
                    } else {
                        Write-Host "`n  search-metadata exited with code $processExitCode" -ForegroundColor Yellow
                    }
                }
            }
        }
    }
}

# ========== SUMMARY ==========
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "AUDIT COMPLETE!" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Cyan

Write-Host "`n--- SUMMARY ---" -ForegroundColor Cyan
Write-Host "  Albums scanned: $($auditResults.Count)" -ForegroundColor White
Write-Host "  OK: $okCount" -ForegroundColor Green
Write-Host "  Flagged: $($flaggedResults.Count)" -ForegroundColor $(if ($flaggedResults.Count -gt 0) { "Yellow" } else { "Green" })
if (-not $ReportOnly -and $flaggedResults.Count -gt 0 -and $copyConfirm) {
    Write-Host "  Copied to: $OutputPath" -ForegroundColor White
}
if ($null -ne $processExitCode) {
    $processColor = if ($processExitCode -eq 0) { "Green" } else { "Yellow" }
    $processStatus = if ($processExitCode -eq 0) { "Success" } else { "Exited with code $processExitCode" }
    Write-Host "  Metadata processing: $processStatus" -ForegroundColor $processColor
}
Write-Host "  Log file: $($script:LogFile)" -ForegroundColor White

if ($flaggedResults.Count -gt 0) {
    Write-Host "`n--- FLAGGED ALBUMS ---" -ForegroundColor Yellow
    foreach ($r in $flaggedResults) {
        Write-Host "  $($r.RelPath)" -ForegroundColor Yellow
        foreach ($issue in $r.Issues) {
            Write-Host "    - $issue" -ForegroundColor Yellow
        }
    }
}

Write-Host "`n========================================`n" -ForegroundColor Cyan

Show-CoffeeBadge

$host.UI.RawUI.WindowTitle = "audit-metadata - DONE ($($flaggedResults.Count) flagged / $($auditResults.Count) scanned)"

Write-Log "========== AUDIT COMPLETE =========="
Write-Log "Scanned: $($auditResults.Count), OK: $okCount, Flagged: $($flaggedResults.Count)"
