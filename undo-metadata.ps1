param(
    [Parameter(Mandatory=$true)]
    [string]$LogFile,

    [Parameter()]
    [switch]$DryRun
)

# Ensure metaflac (and other external tools) output is read as UTF-8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# ========== HELPER FUNCTIONS ==========

function Assert-MetaflacInstalled {
    if (Get-Command metaflac -ErrorAction SilentlyContinue) { return }

    # Refresh PATH from registry first
    $machinePath = [System.Environment]::GetEnvironmentVariable("PATH", "Machine")
    $userPath    = [System.Environment]::GetEnvironmentVariable("PATH", "User")
    $env:PATH    = "$machinePath;$userPath"
    if (Get-Command metaflac -ErrorAction SilentlyContinue) { return }

    Write-Host ""
    Write-Host "  metaflac is not installed." -ForegroundColor Yellow
    Write-Host "  It is required to restore tags in FLAC files." -ForegroundColor Yellow
    Write-Host "  It can be installed automatically via winget (Windows Package Manager)." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Install now? [Y/N] (auto-Yes in 30s): " -NoNewline -ForegroundColor White

    $key = $null
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 30) {
        try {
            if ([Console]::KeyAvailable) { $key = [Console]::ReadKey($true); break }
        } catch [System.InvalidOperationException] {
            # Console input is redirected (e.g. running non-interactively) - KeyAvailable
            # throws every time in that case. Stop polling immediately rather than
            # re-throwing on every 200ms tick until the timeout naturally elapses; the
            # existing null-$key fallback below already does the right thing (auto-Yes).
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
    if ($script:UndoLogFile) {
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        $entry = "[$timestamp] $Message"
        Add-Content -LiteralPath $script:UndoLogFile -Value $entry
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

# ========== MAIN SCRIPT ==========

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "Undo Metadata Changes" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# Resolve wildcard in log file path
$resolvedFiles = @(Resolve-Path $LogFile -ErrorAction SilentlyContinue)
if ($resolvedFiles.Count -eq 0) {
    Write-Host "`nError: Log file not found: $LogFile" -ForegroundColor Red
    exit 1
}
if ($resolvedFiles.Count -gt 1) {
    Write-Host "`nMultiple log files match the pattern. Please specify a single file:" -ForegroundColor Yellow
    foreach ($f in $resolvedFiles) {
        Write-Host "  $($f.Path)" -ForegroundColor Gray
    }
    exit 1
}
$LogFile = $resolvedFiles[0].Path

Write-Host "`n  Log file: $LogFile" -ForegroundColor White

# Ensure metaflac is installed
Assert-MetaflacInstalled

# Setup undo log
$logDir = "C:\Music\logs"
if (!(Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logTimestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$script:UndoLogFile = Join-Path $logDir "undo-metadata_${logTimestamp}.log"

Write-Log "========== UNDO METADATA SESSION STARTED =========="
Write-Log "Source log: $LogFile"
Write-Log "DryRun: $DryRun"

# Window title
$host.UI.RawUI.WindowTitle = "undo-metadata - $LogFile"

# ========== STEP 1: PARSE LOG ==========
Write-Host "`n[STEP 1/4] Parsing log file..." -ForegroundColor Green

$baselines = @()
$renames = @()
$coverArts = @()

$logLines = Get-Content -LiteralPath $LogFile -Encoding UTF8
foreach ($line in $logLines) {
    # Strip timestamp prefix: [2026-02-24 12:34:56] UNDO_...
    if ($line -match '^\[[\d\-\s:]+\]\s*(.+)$') {
        $content = $Matches[1]
    } else {
        continue
    }

    if ($content -match '^UNDO_BASELINE\|(.+)$') {
        $parts = $Matches[1] -split '\|'
        $filePath = $parts[0]
        $tags = @{}
        for ($i = 1; $i -lt $parts.Count; $i++) {
            if ($parts[$i] -match '^([^=]+)=(.*)$') {
                $tags[$Matches[1]] = $Matches[2]
            }
        }
        $baselines += @{ FilePath = $filePath; Tags = $tags }
    }
    elseif ($content -match '^UNDO_RENAME\|(.+)\|(.+)$') {
        $renames += @{ NewPath = $Matches[1]; OldPath = $Matches[2] }
    }
    elseif ($content -match '^UNDO_COVER_ART\|(.+)\|(.+)\|(.+)$') {
        $coverArts += @{ FolderPath = $Matches[1]; DownloadedFile = $Matches[2]; HadExistingArt = $Matches[3] }
    }
}

Write-Host "  Found $($baselines.Count) tag baseline(s)" -ForegroundColor White
Write-Host "  Found $($renames.Count) rename(s)" -ForegroundColor White
Write-Host "  Found $($coverArts.Count) cover art change(s)" -ForegroundColor White
Write-Log "Parsed: $($baselines.Count) baselines, $($renames.Count) renames, $($coverArts.Count) cover arts"

if ($baselines.Count -eq 0 -and $renames.Count -eq 0 -and $coverArts.Count -eq 0) {
    Write-Host "`n  No undo data found in log file." -ForegroundColor Yellow
    Write-Host "  This log may predate undo support, or no changes were applied." -ForegroundColor Gray
    Write-Log "No undo data found"
    exit 0
}

# ========== STEP 2: PREVIEW ==========
Write-Host "`n[STEP 2/4] Preview undo operations..." -ForegroundColor Green

if ($renames.Count -gt 0) {
    Write-Host "`n  --- File Renames (will be reversed) ---" -ForegroundColor Cyan
    foreach ($r in $renames) {
        $newName = Split-Path -Leaf $r.NewPath
        $oldName = Split-Path -Leaf $r.OldPath
        Write-Host "    $newName -> $oldName" -ForegroundColor Yellow
    }
}

if ($baselines.Count -gt 0) {
    Write-Host "`n  --- Tags (will be restored to original values) ---" -ForegroundColor Cyan
    # Group by folder for cleaner display
    $folders = $baselines | ForEach-Object { Split-Path -Parent $_.FilePath } | Sort-Object -Unique
    foreach ($folder in $folders) {
        $folderBaselines = @($baselines | Where-Object { (Split-Path -Parent $_.FilePath) -eq $folder })
        $relFolder = Split-Path -Leaf $folder
        $artist = $folderBaselines[0].Tags["ARTIST"]
        $album = $folderBaselines[0].Tags["ALBUM"]
        if ($artist -and $album) {
            Write-Host "    $artist - $album ($($folderBaselines.Count) files)" -ForegroundColor Yellow
        } else {
            Write-Host "    $relFolder ($($folderBaselines.Count) files)" -ForegroundColor Yellow
        }
    }
}

if ($coverArts.Count -gt 0) {
    Write-Host "`n  --- Cover Art (will be removed if newly downloaded) ---" -ForegroundColor Cyan
    foreach ($c in $coverArts) {
        $artName = Split-Path -Leaf $c.DownloadedFile
        if ($c.HadExistingArt -eq "True") {
            Write-Host "    $artName (was pre-existing, will keep)" -ForegroundColor Gray
        } else {
            Write-Host "    $artName (will be deleted)" -ForegroundColor Yellow
        }
    }
}

# ========== STEP 3: CONFIRM ==========
Write-Host "`n[STEP 3/4] Confirm undo..." -ForegroundColor Green

if ($DryRun) {
    Write-Host "`n  [DRY RUN] No changes will be made." -ForegroundColor Cyan
    Write-Log "[DRY RUN] Preview only, no changes made"
} else {
    Write-Host "`n  Apply undo? [Y/n] " -NoNewline -ForegroundColor White
    try {
        $key = [Console]::ReadKey($true)
        Write-Host $key.KeyChar
    } catch [System.InvalidOperationException] {
        # Console input is redirected (e.g. running non-interactively) - there is no way
        # to read a real answer. Unlike the auto-Yes timeout prompts elsewhere in this
        # repo, this gates an irreversible file-modifying action with no timeout of its
        # own, so an unreadable prompt must fail safe (treated as explicit No), never as
        # silent consent. Before this fix, a $null $key here made the -eq "N" check below
        # false, so a failed read was indistinguishable from someone pressing Y.
        Write-Host "N (no interactive console - treating as declined)" -ForegroundColor Yellow
        $key = [PSCustomObject]@{ KeyChar = 'N' }
    }
    if ("$($key.KeyChar)".ToUpper() -eq "N") {
        Write-Host "`n  Cancelled by user." -ForegroundColor Yellow
        Write-Log "User cancelled undo"
        exit 0
    }
    Write-Log "User confirmed undo"
}

# ========== STEP 4: EXECUTE ==========
Write-Host "`n[STEP 4/4] Executing undo..." -ForegroundColor Green

$renameSuccess = 0
$renameFailed = 0
$tagSuccess = 0
$tagFailed = 0
$artRemoved = 0

# 1. Reverse renames FIRST (so BASELINE file paths are valid)
if ($renames.Count -gt 0) {
    Write-Host "`n  Reversing renames..." -ForegroundColor Cyan
    foreach ($r in $renames) {
        if ($DryRun) {
            Write-Host "    [DRY RUN] Would rename $(Split-Path -Leaf $r.NewPath) -> $(Split-Path -Leaf $r.OldPath)" -ForegroundColor Cyan
            $renameSuccess++
            continue
        }
        if (Test-Path -LiteralPath $r.NewPath) {
            try {
                $oldName = Split-Path -Leaf $r.OldPath
                Rename-Item -LiteralPath $r.NewPath -NewName $oldName -ErrorAction Stop
                Write-Host "    $(Split-Path -Leaf $r.NewPath) -> $oldName" -ForegroundColor Gray
                Write-Log "  Reversed rename: $(Split-Path -Leaf $r.NewPath) -> $oldName"
                $renameSuccess++
            } catch {
                Write-Host "    Failed to rename $(Split-Path -Leaf $r.NewPath): $_" -ForegroundColor Red
                Write-Log "  ERROR reversing rename $(Split-Path -Leaf $r.NewPath): $_"
                $renameFailed++
            }
        } else {
            Write-Host "    File not found: $($r.NewPath)" -ForegroundColor Yellow
            Write-Log "  SKIP: file not found: $($r.NewPath)"
            $renameFailed++
        }
    }
}

# 2. Restore tags from baselines
if ($baselines.Count -gt 0) {
    Write-Host "`n  Restoring tags..." -ForegroundColor Cyan
    foreach ($b in $baselines) {
        $filePath = $b.FilePath
        if ($DryRun) {
            Write-Host "    [DRY RUN] Would restore tags for $(Split-Path -Leaf $filePath)" -ForegroundColor Cyan
            $tagSuccess++
            continue
        }
        if (-not (Test-Path -LiteralPath $filePath)) {
            Write-Host "    File not found: $filePath" -ForegroundColor Yellow
            Write-Log "  SKIP: file not found: $filePath"
            $tagFailed++
            continue
        }

        try {
            # Remove current tags
            $removeArgs = @(
                "--remove-tag=TITLE",
                "--remove-tag=ARTIST",
                "--remove-tag=ALBUM",
                "--remove-tag=ALBUMARTIST",
                "--remove-tag=TRACKNUMBER",
                "--remove-tag=TRACKTOTAL",
                "--remove-tag=DATE",
                "--remove-tag=GENRE",
                "--remove-tag=MUSICBRAINZ_ALBUMID"
            )
            & metaflac @removeArgs $filePath 2>$null

            # Restore original tags (only set non-empty values)
            $setArgs = @()
            foreach ($tagName in @("TITLE", "ARTIST", "ALBUM", "ALBUMARTIST", "TRACKNUMBER", "TRACKTOTAL", "DATE", "GENRE", "MUSICBRAINZ_ALBUMID")) {
                $tagValue = $b.Tags[$tagName]
                if ($tagValue) {
                    $setArgs += "--set-tag=$tagName=$tagValue"
                }
            }
            if ($setArgs.Count -gt 0) {
                & metaflac @setArgs $filePath 2>$null
            }

            Write-Host "    Restored: $(Split-Path -Leaf $filePath)" -ForegroundColor Gray
            Write-Log "  Restored tags: $(Split-Path -Leaf $filePath)"
            $tagSuccess++
        } catch {
            Write-Host "    Failed to restore tags for $(Split-Path -Leaf $filePath): $_" -ForegroundColor Red
            Write-Log "  ERROR restoring tags: $(Split-Path -Leaf $filePath): $_"
            $tagFailed++
        }
    }
}

# 3. Remove downloaded cover art (only if it was newly downloaded, not pre-existing)
if ($coverArts.Count -gt 0) {
    Write-Host "`n  Removing downloaded cover art..." -ForegroundColor Cyan
    foreach ($c in $coverArts) {
        if ($c.HadExistingArt -eq "True") {
            Write-Host "    Skipping $($c.DownloadedFile) (was pre-existing)" -ForegroundColor Gray
            continue
        }
        if ($DryRun) {
            Write-Host "    [DRY RUN] Would delete $(Split-Path -Leaf $c.DownloadedFile)" -ForegroundColor Cyan
            $artRemoved++
            continue
        }
        if (Test-Path -LiteralPath $c.DownloadedFile) {
            try {
                Remove-Item -LiteralPath $c.DownloadedFile -Force -ErrorAction Stop
                Write-Host "    Deleted: $(Split-Path -Leaf $c.DownloadedFile)" -ForegroundColor Gray
                Write-Log "  Deleted cover art: $($c.DownloadedFile)"
                $artRemoved++
            } catch {
                Write-Host "    Failed to delete $($c.DownloadedFile): $_" -ForegroundColor Red
                Write-Log "  ERROR deleting cover art: $($c.DownloadedFile): $_"
            }
        } else {
            Write-Host "    File not found: $($c.DownloadedFile)" -ForegroundColor Yellow
        }
    }
}

# ========== SUMMARY ==========
$dryRunLabel = if ($DryRun) { "[DRY RUN] " } else { "" }

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "${dryRunLabel}UNDO COMPLETE!" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Cyan

Write-Host "`n--- ${dryRunLabel}SUMMARY ---" -ForegroundColor Cyan
if ($renames.Count -gt 0) {
    Write-Host "  Renames reversed: $renameSuccess/$($renames.Count)" -ForegroundColor White
    if ($renameFailed -gt 0) {
        Write-Host "  Rename failures: $renameFailed" -ForegroundColor Red
    }
}
if ($baselines.Count -gt 0) {
    Write-Host "  Tags restored: $tagSuccess/$($baselines.Count)" -ForegroundColor White
    if ($tagFailed -gt 0) {
        Write-Host "  Tag failures: $tagFailed" -ForegroundColor Red
    }
}
if ($coverArts.Count -gt 0) {
    Write-Host "  Cover art removed: $artRemoved" -ForegroundColor White
}
Write-Host "  Source log: $LogFile" -ForegroundColor White
Write-Host "  Undo log: $($script:UndoLogFile)" -ForegroundColor White

Write-Host "`n========================================`n" -ForegroundColor Cyan

Show-CoffeeBadge

$host.UI.RawUI.WindowTitle = "undo-metadata - DONE"

Write-Log "========== UNDO SESSION COMPLETE =========="
Write-Log "Renames reversed: $renameSuccess/$($renames.Count)"
Write-Log "Tags restored: $tagSuccess/$($baselines.Count)"
Write-Log "Cover art removed: $artRemoved"
