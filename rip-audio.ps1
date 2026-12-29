param(
    [Parameter()]
    [string]$album = "",

    [Parameter()]
    [string]$artist = "",

    [Parameter()]
    [string]$Drive = "",

    [Parameter()]
    [string]$OutputDrive = "",

    [Parameter()]
    [string]$format = "flac",

    [Parameter()]
    [switch]$RequireMusicBrainz,

    [Parameter()]
    [int]$Quality = 0,

    [Parameter()]
    [switch]$Queue,

    [Parameter()]
    [switch]$ProcessQueue,

    [Parameter()]
    [ValidateRange(0, 3)]
    [int]$ParanoiaLevel = -1,

    [Parameter()]
    [ValidateRange(1, 100)]
    [int]$Retries = -1,

    # Prints a clickable eBay UK sold-listings search URL for the ripped album at the
    # end of the FILE SUMMARY - not run automatically, since it's a convenience for
    # deciding what a physical disc might be worth, not part of the rip itself.
    [Parameter()]
    [switch]$CheckEbayPrice,

    # Which disc of a set this is: saved in its own "Disc N" folder inside the album's.
    # 0 = an album on one disc, straight in the album's folder.
    [Parameter()]
    [ValidateRange(0, 99)]
    [Alias('DiscNum')] # its name until 2026-12-29
    [int]$Disc = 0,

    # An audiobook or a course on CD. Kept like a TV series: one folder per book, one folder
    # per disc, in the Audiobooks library:
    #   F:\Audiobooks\<Author>\<Title>\Disc 2\<Title> - Disc 2 - 01 - <Track>.mp3
    # -album is the title, -artist the author or publisher, -Disc the disc (0 = one disc,
    # straight in the title's folder).
    [Parameter()]
    [switch]$Audiobook,

    # How many discs the set has; with -Audiobook and -Disc it goes in the files' tags.
    [Parameter()]
    [ValidateRange(0, 99)]
    [int]$TotalDiscs = 0,

    # Save into this folder instead of <OutputDrive>\Music (or \Audiobooks). The artist's and
    # album's own folders are made inside it. Must be on a drive with a letter.
    [Parameter()]
    [string]$OutputFolder = "",

    # No questions: every prompt gets a safe answer (see Get-UnattendedAnswer) and the
    # answer is printed. For front ends such as RipDisc's Windows app, which run this
    # script with its output in their own window and cannot answer prompts. A question
    # with no safe answer (album name needed, drive not ready) stops the rip instead.
    [Parameter()]
    [switch]$Unattended,

    # What a front end already knows about the CD: a JSON file with discId and, when the names
    # were found, releaseId, artist, album and tracks. Its track names are used when MusicBrainz
    # does not answer at rip time, and only if cyanrip read that same disc.
    [Parameter()]
    [string]$DiscInfo = "",

    # Skip step 3: no cover art download or embedding (cyanrip may still save the cover
    # it gets from MusicBrainz). For people who manage artwork in their music player.
    [Parameter()]
    [switch]$NoCoverArt
)

# The safe answer to a prompt in -Unattended mode: never overwrite, never guess a name.
# Returns @{ Answer = '...' } or @{ Stop = 'why' }. Kept a pure function so tests can call it.
function Get-UnattendedAnswer {
    param([string]$Prompt)
    $p = "$Prompt"
    switch -Regex ($p) {
        '^Enter release number'            { return @{ Answer = '1' } }                     # best MusicBrainz match
        'Continue without metadata'        { return @{ Answer = 'y' } }                     # names fixed afterwards
        '^\s*Choice \(R/s\)'               { return @{ Answer = 's' } }                     # data error: skip, keep going
        '^Choice \(R/q\)'                  { return @{ Answer = 'q' } }                     # -RequireMusicBrainz and no MusicBrainz
        '^Continue anyway\? \(y/N\)'        { return @{ Answer = 'y' } }                     # long path warning
        '^Press Enter to continue'         { return @{ Answer = '' } }
        '^Artist name'                     { return @{ Answer = '' } }
        'version suffix'                   { return @{ Answer = '' } }
        '^Output drive \(Enter'             { return @{ Answer = '' } }                      # the default
        '^Rip from .+ anyway'              { return @{ Answer = 'n' } }
        '^Insert disc for'                 { return @{ Answer = 'Q' } }
        '^Enter (\d+(, \d+)*),? or (\d+)$' {
            # "Folder already exists" menus: the last real option is Abort (never overwrite)
            $numbers = @([regex]::Matches($p, '\d+') | ForEach-Object { [int]$_.Value })
            return @{ Answer = "$($numbers[-1] - 1)" }
        }
        '^Album name'                      { return @{ Stop = 'No album name was found for this CD. Rip it with rip-audio.ps1 in PowerShell to type the name.' } }
        'different output drive'           { return @{ Stop = 'The output drive is not ready.' } }
        '^Select drive'                    { return @{ Stop = 'No drive was given (-Drive).' } }
        'Clean the disc'                   { return @{ Stop = 'The disc has read errors that need cleaning.' } }
        default                            { return @{ Answer = '' } }                      # Enter = the prompt's own default
    }
}

if ($Unattended) {
    # Functions win over cmdlets, so every Read-Host below (and in the prompt helpers'
    # default readers) comes here instead of waiting for a keyboard nobody is at
    function Read-Host {
        param([Parameter(Position = 0)][object]$Prompt, [switch]$AsSecureString)
        $result = Get-UnattendedAnswer -Prompt "$Prompt"
        if ($result.Stop) {
            Write-Host "$Prompt" -ForegroundColor White
            Write-Host "STOPPED (no questions mode): $($result.Stop)" -ForegroundColor Red
            exit 3
        }
        Write-Host "$Prompt`: $($result.Answer)   (answered automatically)" -ForegroundColor DarkGray
        return $result.Answer
    }
}

# ========== WHERE THE FILES GO, AND THEIR NAMES ==========
# The folder an album, or one disc of a set, is saved in.
function Get-AlbumFolder {
    param(
        [string]$OutputDrive,
        [string]$OutputFolder,
        [string]$SafeArtist,
        [string]$SafeAlbum,
        [switch]$Audiobook,
        [int]$Disc
    )
    $root = if ($OutputFolder) { $OutputFolder.TrimEnd('\') } elseif ($Audiobook) { "$OutputDrive\Audiobooks" } else { "$OutputDrive\Music" }
    $parts = @($root, $SafeArtist, $SafeAlbum)
    if ($Disc -gt 0) { $parts += "Disc $Disc" }
    return (@($parts | Where-Object { $_ }) -join '\')
}

# What a file's name says: @{ Disc; Track; Title }, or $null without a track number. Reads
# "01 - Title", cyanrip's "2.01 - Title" and this script's "Book - Disc 2 - 01 - Title".
function Get-TrackNameParts {
    param([string]$BaseName, [string]$Book = "")
    $rest = $BaseName
    $disc = $null
    if ($Book -and $rest.StartsWith("$Book - ", [StringComparison]::OrdinalIgnoreCase)) {
        $rest = $rest.Substring($Book.Length + 3)
        if ($rest -match '^Disc (\d+) - (.*)$') { $disc = [int]$Matches[1]; $rest = $Matches[2] }
    }
    if ($rest -notmatch '^(?:(\d+)\.)?(\d{1,3})(?:\s*-\s*(.*)|(_DATA_ERROR)?)$') { return $null }
    if ($Matches[1]) { $disc = [int]$Matches[1] }
    return @{ Disc = $disc; Track = [int]$Matches[2]; Title = "$($Matches[3])$($Matches[4])" }
}

# "Book - Disc 2 - 01 - Title" for a ripped file; $null when it has no track number.
# Placeholder titles ("Unknown track") are left out, a _DATA_ERROR mark is kept.
function Get-AudiobookTrackName {
    param([string]$BaseName, [string]$Book, [int]$Disc)
    $parts = Get-TrackNameParts -BaseName $BaseName -Book $Book
    if (-not $parts) { return $null }
    $title = $parts.Title
    $mark = if ($title -match '_DATA_ERROR$') { '_DATA_ERROR' } else { '' }
    $title = ($title -replace '_DATA_ERROR$', '').Trim()
    if ($title -match '^(Track\s*\d+|Unknown track.*)$') { $title = '' }
    $name = $Book
    if ($Disc -gt 0) { $name += " - Disc $Disc" }
    $name += " - {0:D2}" -f $parts.Track
    if ($title) { $name += " - $title" }
    return "$name$mark"
}

# Whether a folder beside the expected one can be this rip's own output, which cyanrip wrote
# under a changed name: the same letters and digits, or cut off at an odd character. Never
# another disc's "Disc 10" beside "Disc 1", nor an album that only starts the same way.
function Test-MisnamedFolder {
    param([string]$Name, [string]$Expected)
    if ($Name -eq $Expected -or $Expected -match '^Disc \d+$') { return $false }
    $found = ($Name -replace '[\W_]', '').ToLowerInvariant()
    $wanted = ($Expected -replace '[\W_]', '').ToLowerInvariant()
    return ($found.Length -ge 3 -and $wanted.StartsWith($found, [StringComparison]::Ordinal))
}

# A value for cyanrip's -a list, which splits on ":" and "=". Escaping them is not enough:
# "ZTest\: It's French" came out as "ZTest:album_artist= It's French" (cyanrip 0.9.3), so they
# become dashes. An apostrophe opens a quoted part and does need its backslash.
function ConvertTo-CyanripValue {
    param([string]$Value)
    return "$Value" -replace '"', "'" -replace '\\', '/' -replace '\s*:\s+', ' - ' -replace '[:=]', '-' -replace "'", "\'"
}

# "Abort" was chosen. Without a person there (-Unattended) that is a rip that did not happen,
# so say why and end with 3; ending with 0 told the front end that the CD was done.
function Stop-Aborted {
    param([string]$Why = "")
    if ($Unattended) {
        Write-Host "STOPPED (no questions mode): $Why" -ForegroundColor Red
        Write-Log "Stopped without ripping: $Why"
        Enable-ConsoleClose
        exit 3
    }
    Write-Host "Aborted by user." -ForegroundColor Yellow
    Enable-ConsoleClose
    exit 0
}

if ($Audiobook -and ($Queue -or $ProcessQueue)) {
    Write-Host "ERROR: -Audiobook cannot be used with the queue yet." -ForegroundColor Red
    exit 1
}
# Which disc of a set is being ripped (0 = not one of a set). For an audiobook the disc's own
# MusicBrainz entry can still fill it in.
$script:SetDisc = $Disc
$script:RunStarted = Get-Date
if ($OutputFolder) {
    if ($OutputFolder -notmatch '^[A-Za-z]:[\\/]') {
        Write-Host "ERROR: -OutputFolder must be a full path on a drive with a letter, like F:\Audiobooks." -ForegroundColor Red
        exit 1
    }
    $OutputFolder = [System.IO.Path]::GetFullPath($OutputFolder).TrimEnd('\')
    $OutputDrive = $OutputFolder.Substring(0, 2)
}

# Ensure cyanrip/metaflac output is decoded as UTF-8 (PS5.1 defaults to system locale)
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# ========== STEP TRACKING ==========
# Define the 4 processing steps
$script:AllSteps = @(
    @{ Number = 1; Name = "cyanrip rip"; Description = "Rip audio CD to audio files" }
    @{ Number = 2; Name = "Verify output"; Description = "Verify ripped files exist" }
    @{ Number = 3; Name = "Cover art"; Description = "Download album cover art" }
    @{ Number = 4; Name = "Open directory"; Description = "Open output folder" }
)
$script:CompletedSteps = @()
$script:CurrentStep = $null

# cyanrip prints "Album artist: [unknown]" when the MusicBrainz release has no album
# artist (compilations such as Pure Guitar Moods). File those under "Various" (the user's
# chosen compilation folder), not a literal "[unknown]" folder.
$script:CompilationArtist = "Various"
function ConvertFrom-CyanripArtist {
    param([string]$Name)
    $n = "$Name".Trim()
    if (-not $n) { return $null }
    if ($n -match '^\[?unknown\]?$') { return $script:CompilationArtist }
    return $n
}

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

function Get-AlbumSummary {
    if ($artist) {
        return "Album: $album by $artist"
    } else {
        return "Album: $album"
    }
}

function Show-StepsSummary {
    param([switch]$ShowRemaining)

    Write-Host "`n--- STEPS COMPLETED ---" -ForegroundColor Green
    if ($script:CompletedSteps.Count -eq 0) {
        Write-Host "  (none)" -ForegroundColor Gray
    } else {
        foreach ($step in $script:CompletedSteps) {
            Write-Host "  [X] Step $($step.Number)/4: $($step.Name)" -ForegroundColor Green
        }
    }

    if ($ShowRemaining) {
        $remaining = Get-RemainingSteps
        if ($remaining.Count -gt 0) {
            Write-Host "`n--- STEPS REMAINING ---" -ForegroundColor Yellow
            foreach ($step in $remaining) {
                Write-Host "  [ ] Step $($step.Number)/4: $($step.Name) - $($step.Description)" -ForegroundColor Yellow
            }
        }
    }
}

# ========== CLOSE BUTTON PROTECTION ==========
# Disable the console window close button (X) to prevent accidental closure during rip
Add-Type -Name 'ConsoleCloseProtection' -Namespace 'Win32' -MemberDefinition @'
    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")]
    public static extern IntPtr GetSystemMenu(IntPtr hWnd, bool bRevert);
    [DllImport("user32.dll")]
    public static extern bool EnableMenuItem(IntPtr hMenu, uint uIDEnableItem, uint uEnable);
'@

$script:ConsoleWindow = [Win32.ConsoleCloseProtection]::GetConsoleWindow()
$script:ConsoleSystemMenu = [Win32.ConsoleCloseProtection]::GetSystemMenu($script:ConsoleWindow, $false)

function Disable-ConsoleClose {
    # SC_CLOSE = 0xF060, MF_BYCOMMAND = 0x0, MF_GRAYED = 0x1
    [Win32.ConsoleCloseProtection]::EnableMenuItem($script:ConsoleSystemMenu, 0xF060, 0x00000001) | Out-Null
}

function Enable-ConsoleClose {
    # SC_CLOSE = 0xF060, MF_BYCOMMAND = 0x0, MF_ENABLED = 0x0
    [Win32.ConsoleCloseProtection]::EnableMenuItem($script:ConsoleSystemMenu, 0xF060, 0x00000000) | Out-Null
}

# Load System.Web for URL encoding (used in cover art search)
Add-Type -AssemblyName System.Web

# ========== RIP PROGRESS BAR ==========
# The bar that stays at the top of the window while cyanrip runs (whole-disc percentage,
# elapsed, time left), like rip-disc.ps1's MakeMKV bar. cyanrip only reports the percentage
# of the current track, so the whole-disc figure comes from the disc's total time and the
# length of each finished track, both of which cyanrip prints; the tracks still to come count
# as the average of the time that is left. Keep these five functions identical in
# rip-audio.ps1 and continue-rip-audio.ps1 (tests/Test-RipProgress.ps1 checks).
function New-RipProgress {
    param([string]$Title, [string[]]$CyanripArgs)
    $listIdx = [array]::IndexOf($CyanripArgs, '-l')
    $tracks = if ($listIdx -ge 0) { @($CyanripArgs[$listIdx + 1] -split ',' | ForEach-Object { [int]$_ }) } else { @() }
    return @{ Title = $Title; Tracks = $tracks; DiscTracks = 0; DiscSeconds = 0; Seconds = @{}; Finished = @(); Track = 0; TrackPercent = 0.0
        Best = 0.0; Started = $null; LastLine = $null; LastDrawn = [datetime]::MinValue; Shown = $false; LastText = $null
        Left = "calculating..."; LeftKey = $null }
}

# Takes what the bar needs from one line of cyanrip output.
function Update-RipProgress {
    param($Progress, [string]$Line, [datetime]$Now = (Get-Date))
    $Progress.LastLine = $Now
    if ($Line -match 'track\s+(\d+).*progress\s*-\s*(\d+(?:\.\d+)?)%') {
        $Progress.Track = [int]$Matches[1]
        $Progress.TrackPercent = [double]$Matches[2]
        if (-not $Progress.Started) { $Progress.Started = $Now }
    } elseif ($Line -match 'Track\s+(\d+)\s+ripped and encoded successfully') {
        $Progress.Finished += [int]$Matches[1]
        $Progress.TrackPercent = 100.0
    } elseif ($Line -match '^\s*Duration:\s+(\d+):(\d+):(\d+)' -and $Progress.Finished.Count -gt 0) {
        $Progress.Seconds[$Progress.Finished[-1]] = [int]$Matches[1] * 3600 + [int]$Matches[2] * 60 + [int]$Matches[3]
    } elseif ($Line -match '^Disc tracks:\s+(\d+)') {
        $Progress.DiscTracks = [int]$Matches[1]
    } elseif ($Line -match '^Total time:\s+(\d+):(\d+):(\d+)') {
        $Progress.DiscSeconds = [int]$Matches[1] * 3600 + [int]$Matches[2] * 60 + [int]$Matches[3]
    }
}

# Short human-readable duration: "45s", "12m 03s", "1h 05m"
function Format-RipDuration {
    param([TimeSpan]$Span)
    if ($Span.TotalHours -ge 1) { return ("{0}h {1:00}m" -f [int][math]::Floor($Span.TotalHours), $Span.Minutes) }
    if ($Span.TotalMinutes -ge 1) { return ("{0}m {1:00}s" -f [int][math]::Floor($Span.TotalMinutes), $Span.Seconds) }
    return ("{0}s" -f [int][math]::Floor($Span.TotalSeconds))
}

# The bar's texts: @{ Percent; Status; Operation }, or $null before the first track starts.
function Get-RipProgressView {
    param($Progress, [datetime]$Now = (Get-Date))
    if (-not $Progress.Started) { return $null }
    $count = if ($Progress.Tracks.Count -gt 0) { $Progress.Tracks.Count } else { $Progress.DiscTracks }
    $fraction = 0.0
    if ($count -gt 0) {
        $known = 0.0
        foreach ($s in $Progress.Seconds.Values) { $known += $s }
        $unknownOnDisc = $Progress.DiscTracks - $Progress.Seconds.Count
        # Without a total time every track counts the same
        $average = if ($Progress.DiscSeconds -gt $known -and $unknownOnDisc -gt 0) { ($Progress.DiscSeconds - $known) / $unknownOnDisc } else { 240.0 }
        $done = 0.0
        foreach ($t in $Progress.Finished) { $done += $(if ($Progress.Seconds.ContainsKey($t)) { $Progress.Seconds[$t] } else { $average }) }
        if ($Progress.Finished -notcontains $Progress.Track) { $done += $average * $Progress.TrackPercent / 100 }
        $total = $known + $average * [math]::Max(0, $count - $Progress.Seconds.Count)
        if ($total -gt 0) { $fraction = [math]::Min(1.0, $done / $total) }
    }
    # A track longer or shorter than the average corrects the figure; never show it going back
    $Progress.Best = [math]::Max($Progress.Best, $fraction)
    $fraction = $Progress.Best

    $elapsed = $Now - $Progress.Started
    # Time left and finish time are worked out once per finished track (and again when its
    # length arrives), not every second: in between they stay as they are.
    $key = "$($Progress.Finished.Count)/$($Progress.Seconds.Count)"
    if ($Progress.Finished.Count -gt 0 -and $key -ne $Progress.LeftKey -and $fraction -ge 0.01 -and $elapsed.TotalSeconds -ge 20) {
        $remaining = [TimeSpan]::FromSeconds($elapsed.TotalSeconds * (1 - $fraction) / $fraction)
        $Progress.Left = "~$(Format-RipDuration $remaining) | will finish at about $(($Now + $remaining).ToString('HH:mm'))"
        $Progress.LeftKey = $key
    }
    # Whole minutes, so the text does not change every second
    $elapsedText = if ($elapsed.TotalHours -ge 1) { Format-RipDuration $elapsed } else { "$([int][math]::Floor($elapsed.TotalMinutes))m" }
    $percent = [int][math]::Floor($fraction * 100)
    $operation = "Track $($Progress.Track)$(if ($Progress.DiscTracks) { " of $($Progress.DiscTracks)" }) - $([int][math]::Floor($Progress.TrackPercent))%"
    $quiet = $Now - $Progress.LastLine
    if ($quiet.TotalSeconds -ge 30) { $operation += " - nothing from the drive for $(Format-RipDuration $quiet)" }
    return @{ Percent = $percent; Status = "Disc $percent% | Elapsed $elapsedText | Left $($Progress.Left)"; Operation = $operation }
}

# Draws the bar, at most once a second and only when its text changed, or removes it (-Hide). Hide it before every
# Write-Host: in Windows PowerShell 5.1 under Windows Terminal a line written while the bar
# is drawn leaves a dead copy of the bar in the scrollback. The next call draws it again.
function Show-RipProgress {
    param($Progress, [switch]$Hide)
    if ($Hide) {
        if ($Progress.Shown) { Write-Progress -Id 1 -Activity "Ripping" -Completed; $Progress.Shown = $false }
        return
    }
    $now = Get-Date
    if ($Progress.Shown -and ($now - $Progress.LastDrawn).TotalSeconds -lt 1) { return }
    $view = Get-RipProgressView -Progress $Progress -Now $now
    if (-not $view) { return }
    $text = "$($view.Percent)|$($view.Status)|$($view.Operation)"
    if ($Progress.Shown -and $text -ceq $Progress.LastText) { $Progress.LastDrawn = $now; return }
    Write-Progress -Id 1 -Activity "Ripping $($Progress.Title)" -Status $view.Status -PercentComplete $view.Percent -CurrentOperation $view.Operation
    $Progress.LastDrawn = $now
    $Progress.LastText = $text
    $Progress.Shown = $true
}

# ========== HELPER FUNCTIONS ==========
function Test-TrackIntegrity {
    param([string]$FilePath)
    $ext = [System.IO.Path]::GetExtension($FilePath).ToLower()
    if ($ext -eq ".flac") {
        # Verified live against the installed FLAC 1.5.0: metaflac has no --test option at
        # all (it only edits/reads metadata blocks, it never decodes the audio stream) --
        # "metaflac --test" always printed "unrecognized option" usage text and exited 1,
        # so this check was unconditionally returning $false for every FLAC file regardless
        # of validity. "flac --test" (the decoder, bundled in the same install) is the tool
        # that actually verifies a FLAC file decodes cleanly; confirmed it correctly passes
        # a good file and fails a deliberately truncated one.
        $flacExe = Get-Command flac -ErrorAction SilentlyContinue
        if ($flacExe) {
            & flac --test --totally-silent $FilePath 2>$null
            return $LASTEXITCODE -eq 0
        }
    }
    # For non-FLAC or no flac.exe: check file size > 10KB
    return (Get-Item -LiteralPath $FilePath).Length -gt 10240
}

# Says every couple of minutes that a silent drive is still being waited for, so a stuck
# rip never just sits there. Returns the number of notices given so far.
function Show-DriveSilence {
    param([double]$SilentMinutes, [double]$NoticeMinutes, [double]$LimitMinutes, [int]$Shown = 0)
    if ($NoticeMinutes -le 0) { return $Shown }
    $due = [int][Math]::Floor($SilentMinutes / $NoticeMinutes)
    if ($due -le $Shown) { return $Shown }
    $text = "Nothing from the drive for $([Math]::Round($SilentMinutes)) minute(s). Slow drives and marked discs can take a few; it is stopped after $([Math]::Round($LimitMinutes)) if this goes on."
    Write-Host $text -ForegroundColor Yellow
    Write-Log $text
    return $due
}

# Asks cyanrip about the disc (-I) without waiting for ever: a drive that cannot read the
# disc may never answer. Returns the lines it printed; $script:DriveStuck is set when it had
# to be stopped, and further questions are then not asked.
function Invoke-CyanripQuery {
    param([string[]]$Arguments, [double]$LimitMinutes = $setupTimeoutMinutes)
    if ($script:DriveStuck) { return @() }
    if ($LimitMinutes -le 0) { $LimitMinutes = 8 }
    $psi = [System.Diagnostics.ProcessStartInfo]::new((Get-Command cyanrip -ErrorAction Stop).Source)
    $psi.Arguments = (@($Arguments | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' ')
    $psi.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $proc = [System.Diagnostics.Process]::new(); $proc.StartInfo = $psi
    [void]$proc.Start()
    try {
        $stdout = $proc.StandardOutput.ReadToEndAsync(); $stderr = $proc.StandardError.ReadToEndAsync()
        $started = Get-Date; $shown = 0
        while (-not $proc.WaitForExit(200)) {
            $minutes = ((Get-Date) - $started).TotalMinutes
            if ($minutes -ge $LimitMinutes) {
                $script:DriveStuck = $true
                Write-Host "`n*** The drive did not say what is on the disc in $([Math]::Round($LimitMinutes)) minute(s) - no longer waiting ***" -ForegroundColor Red
                Write-Log "Disc query timeout: no answer in $LimitMinutes minute(s) -- killing cyanrip"
                try { $proc.Kill() } catch {}
                break
            }
            $shown = Show-DriveSilence -SilentMinutes $minutes -NoticeMinutes $silenceNoticeMinutes -LimitMinutes $LimitMinutes -Shown $shown
        }
        # A drive that hangs can keep even a killed cyanrip open for a while
        if (-not [System.Threading.Tasks.Task]::WaitAll(@($stdout, $stderr), 10000)) { return @() }
        $global:LASTEXITCODE = $proc.ExitCode
        return @(($stdout.Result + "`n" + $stderr.Result) -split '\r?\n' | Where-Object { $_ })
    } finally {
        if (-not $proc.HasExited) { try { $proc.Kill() } catch {} }
    }
}

# How long a drive may say nothing. cyanrip prints nothing while it sets the disc up (TOC, MCN,
# gaps, AccurateRip); on a slow drive that took 5m23s (2026-12-06, Neil Young Greatest Hits in a
# GP75N), so this must stay above that. It was 20 minutes, twice: The Best of The Doors sat for
# 38 minutes with nothing read (2026-12-29).
$setupTimeoutMinutes = 8
$silenceNoticeMinutes = 2
$script:DriveStuck = $false
if ($env:RIPAUDIO_STALL_MINUTES) { $setupTimeoutMinutes = [double]$env:RIPAUDIO_STALL_MINUTES; $silenceNoticeMinutes = $setupTimeoutMinutes / 3 }   # for tests

function Get-DiscTrackCount {
    param([string]$OutputDir, [string]$DriveLetter, [switch]$Fresh)
    # Try cue file first (avoids disc query and multiple-release prompts) -- unless
    # -Fresh is given, which skips straight to a live disc query. A cue file written
    # during a rip that later crashed can still carry a track count corrupted by the
    # same flaky connection that caused the crash, so callers recovering from a crash
    # should not trust it.
    $cueFile = if (-not $Fresh) { Get-ChildItem -LiteralPath $OutputDir -Filter "*.cue" -ErrorAction SilentlyContinue | Select-Object -First 1 }
    if ($cueFile) {
        $cueContent = Get-Content -LiteralPath $cueFile.FullName -Raw -ErrorAction SilentlyContinue
        if ($cueContent) {
            $trackMatches = [regex]::Matches($cueContent, 'TRACK (\d+) AUDIO')
            if ($trackMatches.Count -gt 0) {
                return $trackMatches.Count
            }
        }
    }
    # Fallback: query disc (may fail if multiple releases). -N (skip MusicBrainz) is
    # deliberate here - this function only ever needs the disc's own TOC track count,
    # never metadata, so there is no reason for it to depend on MusicBrainz being
    # reachable. Without -N, a MusicBrainz outage (a recurring issue this session, see
    # Roadmap.md's Backlog) can keep this query from ever reaching/printing
    # "Disc tracks: N" at all, silently defeating -Fresh and falling all the way back
    # to the "could not determine track count" menu - which then offers no per-track
    # resume list and can produce a full re-rip that collides with stale leftover files.
    $output = Invoke-CyanripQuery -Arguments @("-I", "-d", $DriveLetter, "-s", "0", "-N")
    $outputText = $output -join "`n"
    if ($outputText -match 'Disc tracks:\s+(\d+)') {
        return [int]$Matches[1]
    }
    # If multiple releases found, cyanrip doesn't show track count — retry with -R 1
    if ($outputText -match "Multiple releases found") {
        $output2 = Invoke-CyanripQuery -Arguments @("-I", "-d", $DriveLetter, "-s", "0", "-R", "1", "-N")
        $outputText2 = $output2 -join "`n"
        if ($outputText2 -match 'Disc tracks:\s+(\d+)') {
            return [int]$Matches[1]
        }
    }
    return $null
}

# MusicBrainz allows about 1 request per second per IP and answers 503 when that's
# exceeded or the service is overloaded. Every API call goes through here so requests
# are spaced at least 1.1s apart, and a 503/429 is retried after 2s, 4s, then 8s
# instead of failing (or dropping the user into a prompt) on the first refusal.
$script:MbLastRequest = [datetime]::MinValue

# Build a display artist ("A feat. B") from a MusicBrainz release's artist-credit array.
# Returns $null when the release was fetched without inc=artist-credits.
function Get-ReleaseArtistCredit {
    param($Release)
    if (-not $Release -or -not $Release.'artist-credit') { return $null }
    $parts = foreach ($credit in $Release.'artist-credit') { "$($credit.name)$($credit.joinphrase)" }
    $artist = ($parts -join '').Trim()
    if ($artist) { return $artist } else { return $null }
}

# Shown wherever MusicBrainz fails, before the [C]/[R]/[Q] choice: ripping does not
# need MusicBrainz, and the names can be fixed afterwards by the steps that already run
# after the rip. Continue is the default (Enter) - retrying a 503 straight away rarely helps.
# A one-key choice that picks -Default after -Seconds, so an unattended rip is not left
# waiting (the busy-MusicBrainz prompt: Continue is safe, the names are fixed afterwards).
# Shows a countdown; a listed key answers at once, Enter takes the default. With console
# input redirected (tests, piped input) it falls back to Read-Host, where an empty answer
# or end of input is the default.
function Read-ExistingFolderChoice {
    # The "folder already exists" menus: options 1..Count, plus one more that opens the
    # folder in Explorer so the existing files can be looked at before choosing. Opening
    # it shows the same choice again; it never counts as an answer.
    param(
        [int]$Count,
        [string]$Folder,
        [scriptblock]$Reader = { param($Prompt) Read-Host $Prompt },
        [scriptblock]$Opener = { param($Path) Start-Process explorer.exe -ArgumentList "`"$($Path.TrimEnd(''))`"" }
    )
    $open = $Count + 1
    Write-Host "  [$open] Open the folder" -ForegroundColor Yellow
    $numbers = @(1..$open | ForEach-Object { "$_" })
    $list = (($numbers[0..($numbers.Count - 2)]) -join ', ') + ", or $open"
    while ($true) {
        $answer = & $Reader "Enter $list"
        # End of input (closed stdin): the last real option, which is Abort in every
        # menu that can abort (and "No - continue" in the version-suffix one).
        if ($null -eq $answer) { return "$Count" }
        $answer = "$answer".Trim()
        if ($answer -eq "$open") {
            if ($Folder -and (Test-Path -LiteralPath $Folder)) {
                & $Opener $Folder
                Write-Host "Opened $Folder - choose again:" -ForegroundColor Gray
            } else {
                Write-Host "The folder is not there any more: $Folder" -ForegroundColor Red
            }
            continue
        }
        if ($answer -in $numbers) { return $answer }
        Write-Host "Invalid choice. Please enter $list." -ForegroundColor Red
    }
}

function Read-ChoiceWithTimeout {
    param([string]$Prompt, [string[]]$Keys, [string]$Default, [int]$Seconds = 30)
    $keyAvailable = $null
    try { $keyAvailable = [Console]::KeyAvailable } catch [System.InvalidOperationException] { }
    if ($null -eq $keyAvailable) {
        $answer = Read-Host $Prompt
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
        return "$answer".Trim()
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
        $remaining = [math]::Ceiling($Seconds - $sw.Elapsed.TotalSeconds)
        Write-Host ("`r{0} - {1} in {2,2}s: " -f $Prompt, $Default, $remaining) -NoNewline -ForegroundColor White
        if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            if ($key.Key -eq [ConsoleKey]::Enter) { Write-Host ""; return $Default }
            $ch = "$($key.KeyChar)".ToUpper()
            if ($Keys -contains $ch) { Write-Host $ch; return $ch }
        }
        Start-Sleep -Milliseconds 200
    }
    Write-Host ""
    Write-Host "No answer in ${Seconds}s - $Default" -ForegroundColor DarkGray
    Write-Log "No answer to '$Prompt' in ${Seconds}s - took $Default"
    return $Default
}

# Album name for cover searches: without the " Disc N" / " CD N" suffix this script adds
# to multi-disc folders ("The Essential Neil Diamond Disc 2" -> "The Essential Neil Diamond").
function Get-ArtSearchAlbum {
    param([string]$Album)
    return ("$Album" -replace '(?i)\s*[-,]?\s*\b(Disc|CD)\s*\d+\s*$', '').Trim()
}

# Does a search hit's album name match the album? Lower case, letters and digits only, a
# bracketed edition note ignored ("(Remastered)", "[Deluxe Edition]"); then equal, or one
# contains the other when the shorter has 8+ characters. Stops a different album's cover
# being taken just because it came first.
function Test-AlbumTitleMatch {
    param([string]$Found, [string]$Wanted)
    $norm = { param($t) ((("$t" -replace '\([^)]*\)|\[[^\]]*\]', ' ').ToLowerInvariant()) -replace '[^a-z0-9]+', '') }
    $f = & $norm $Found; $w = & $norm $Wanted
    if (-not $f -or -not $w) { return $false }
    if ($f -eq $w) { return $true }
    $short = [Math]::Min($f.Length, $w.Length)
    return ($short -ge 8 -and ($f.Contains($w) -or $w.Contains($f)))
}

function Show-MusicBrainzBusyHelp {
    Write-Host "MusicBrainz is busy or unreachable - the disc can still be ripped." -ForegroundColor Yellow
    if ($script:DiscoveryTitles -and $script:DiscoveryTitles.Tracks.Count -gt 0) {
        $t = $script:DiscoveryTitles
        Write-Host "Track names are already saved from the disc lookup ($($t.Source): $($t.Tracks.Count) tracks, $($t.Album))" -ForegroundColor Green
        Write-Host "- Continue rips now and names the files with them." -ForegroundColor Green
    } else {
        Write-Host "Track names can be fixed after the rip: CDDB (gnudb) first, then" -ForegroundColor Gray
        Write-Host "search-metadata.ps1 (MusicBrainz / Discogs / iTunes / Deezer), then Mp3tag." -ForegroundColor Gray
    }
    Write-Host "  [C] Continue - rip now, fix names afterwards  (Enter, or automatically after 30s)" -ForegroundColor White
    Write-Host "  [R] Retry MusicBrainz" -ForegroundColor White
    Write-Host "  [Q] Quit" -ForegroundColor White
    Write-Host ""
}

# Identify the disc with the SMALLEST MusicBrainz requests first. cyanrip's own lookup asks
# for every release WITH its track listing, the request MusicBrainz refuses first when busy:
# on 2026-12-04 it got 503 four times in a row for a disc the small lookup then found at once.
# 1. cyanrip -I -N reads the disc ID, track count and barcode (MCN) with no network.
# 2. The disc ID with artist names only, then the disc ID alone, then a barcode search.
# Always returns @{ Status; Releases; ByBarcode; Artist; Source; DiscId; TrackCount; RawOutput }.
# Status: 'found', 'unknown' (MusicBrainz answered: not listed), 'busy' (no answer), or
# 'nodisc' (neither a disc ID nor a barcode could be read).
# -Quick: the first request only, no retries (the drive listing). A disc ID already found in
# this run is answered from memory, so the listing and the main lookup share one request.
# -CyanripOutput / -Request are seams for tests; -Request is param($uri, $retryDelays).
$script:DiscIdReleases = @{}
function Get-DiscIdentity {
    param(
        [string]$DriveLetter,
        [string[]]$CyanripOutput = $null,
        [switch]$Quick,
        [scriptblock]$Request = { param($u, $d) Invoke-MusicBrainzRequest -Uri $u -RetryDelays $d }
    )
    if ($null -eq $CyanripOutput) {
        $CyanripOutput = @(Invoke-CyanripQuery -Arguments @("-I", "-N", "-d", $DriveLetter, "-s", "0"))
    }
    $text = $CyanripOutput -join "`n"
    $discId = if ($text -match 'Disc ?ID:\s+(\S+)') { $Matches[1] } elseif ($text -match '[&?]id=([A-Za-z0-9_.~-]+)') { $Matches[1] } else { $null }
    $mcn = if ($text -match 'Disc MCN:\s+(\d{8,14})') { $Matches[1] } else { $null }
    $tracks = if ($text -match 'Disc tracks:\s+(\d+)') { [int]$Matches[1] } else { $null }
    if ($mcn -and $mcn -match '^0+$') { $mcn = $null }   # some discs report an all-zero MCN

    $id = @{ Status = 'nodisc'; Releases = @(); ByBarcode = $false; Artist = $null; Source = $null
        DiscId = $discId; TrackCount = $tracks; RawOutput = $CyanripOutput }
    if (-not $discId -and -not $mcn) { return $id }

    $answered = $false
    if ($discId -and $script:DiscIdReleases.ContainsKey($discId)) {
        $id.Releases = @($script:DiscIdReleases[$discId])
    } elseif ($discId) {
        # 3 tries in all for the main lookup (user, 2026-12-07)
        $lookups = @(@{ Query = '?inc=artist-credits&fmt=json'; Delays = @(2, 4) }, @{ Query = '?fmt=json'; Delays = @(2) })
        if ($Quick) { $lookups = @(@{ Query = '?inc=artist-credits&fmt=json'; Delays = @() }) }
        foreach ($l in $lookups) {
            try {
                $r = & $Request "https://musicbrainz.org/ws/2/discid/$discId$($l.Query)" $l.Delays
                $answered = $true
                $id.Releases = @($r.releases | Where-Object { $_ })
                # Only an answer with artist names is worth reusing
                if ($id.Releases.Count -gt 0 -and $l.Query -match 'artist-credits') { $script:DiscIdReleases[$discId] = $id.Releases }
                break
            } catch {
                Write-Log "Disc ID lookup ($($l.Query)) failed: $($_.Exception.Message)"
                $status = $null
                try { $status = [int]$_.Exception.Response.StatusCode } catch { }
                if ($status -eq 404) { $answered = $true; break }   # not in MusicBrainz: asking again is pointless
            }
        }
    }
    if ($id.Releases.Count -gt 0) { $id.Source = "MusicBrainz disc ID" }

    # Barcode: also fills in the artist when only the plain disc ID lookup got through
    if ($mcn -and -not $Quick -and ($id.Releases.Count -eq 0 -or -not (Get-ReleaseArtistCredit -Release $id.Releases[0]))) {
        try {
            $r = & $Request "https://musicbrainz.org/ws/2/release?query=barcode:$mcn&fmt=json" @(2)
            $hits = @($r.releases | Where-Object { $_ })
            if ($hits.Count -gt 0) {
                if ($id.Releases.Count -eq 0) {
                    $id.Releases = $hits
                    $id.ByBarcode = $true
                    $id.Source = "MusicBrainz barcode"
                } else {
                    $id.Artist = Get-ReleaseArtistCredit -Release $hits[0]
                }
            }
            if (-not $discId) { $answered = $true }
        } catch {
            Write-Log "Barcode lookup failed: $($_.Exception.Message)"
        }
    }
    $id.Status = if ($id.Releases.Count -gt 0) { 'found' } elseif ($answered) { 'unknown' } else { 'busy' }
    return $id
}

function Invoke-MusicBrainzRequest {
    # -RetryDelays: optional lookups (the release picker's extra details) pass a shorter
    # list so a busy MusicBrainz costs seconds, not 14 s per request.
    param([string]$Uri, [int]$TimeoutSec = 10, [switch]$Raw, [int[]]$RetryDelays = @(2, 4, 8))
    $headers = @{
        "User-Agent" = "RipAudio/1.0 (https://github.com/stephenbeale/ripaudio)"
        "Accept" = "application/json"
    }
    $retryDelays = @($RetryDelays)
    for ($attempt = 0; ; $attempt++) {
        $waitMs = 1100 - ((Get-Date) - $script:MbLastRequest).TotalMilliseconds
        if ($waitMs -gt 0) { Start-Sleep -Milliseconds ([int]$waitMs) }
        $script:MbLastRequest = Get-Date
        try {
            if ($Raw) {
                return Invoke-WebRequest -Uri $Uri -Headers $headers -TimeoutSec $TimeoutSec -UseBasicParsing -ErrorAction Stop
            }
            return Invoke-RestMethod -Uri $Uri -Headers $headers -TimeoutSec $TimeoutSec -ErrorAction Stop
        } catch {
            $status = $null
            try { $status = [int]$_.Exception.Response.StatusCode } catch { }
            if ($attempt -ge $retryDelays.Count -or $status -notin @(503, 429)) { throw }
            Write-Host "  MusicBrainz busy (HTTP $status) - retrying in $($retryDelays[$attempt])s..." -ForegroundColor DarkGray
            Write-Log "MusicBrainz HTTP $status for $Uri - retry $($attempt + 1) in $($retryDelays[$attempt])s"
            Start-Sleep -Seconds $retryDelays[$attempt]
        }
    }
}

# Reachability probe for the pre-rip check. Uses a direct lookup (one artist by ID)
# rather than the old release?query=test search, since searches are the most expensive
# requests MusicBrainz serves and the first to be refused under load. Any HTTP answer
# below 500 (a 404 included) proves the API is up; only network errors, 5xx and 429
# after retries count as unreachable. Throws on failure so callers can show the reason.
function Invoke-MusicBrainzHealthCheck {
    try {
        Invoke-MusicBrainzRequest -Uri "https://musicbrainz.org/ws/2/artist/b10bbbfc-cf9e-42e0-be17-e2c3e1d2600d?fmt=json" -Raw | Out-Null
    } catch {
        $status = $null
        try { $status = [int]$_.Exception.Response.StatusCode } catch { }
        if ($status -and $status -lt 500 -and $status -ne 429) { return }
        throw
    }
}

# The -DiscInfo file as @{ DiscId; ReleaseId; Titles }; Titles has the shape of
# Get-ReleaseDiscTitles, or is $null. $null when there is no usable file: it is only a help.
function Read-DiscInfo {
    param([string]$Path)
    if (-not $Path) { return $null }
    try {
        $info = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        if (-not $info.discId) { return $null }
        $names = @($info.tracks | Where-Object { $_ } | ForEach-Object { "$_" })
        $titles = if ($names.Count -gt 0 -and $names.Count -eq @($info.tracks).Count) {
            @{ Artist = "$($info.artist)"; Album = "$($info.album)"; Tracks = $names; Source = 'MusicBrainz' }
        }
        return @{ DiscId = "$($info.discId)"; ReleaseId = "$($info.releaseId)"; Titles = $titles }
    } catch {
        Write-Log "WARNING: -DiscInfo file not used: $($_.Exception.Message)"
        return $null
    }
}

# The ID of the disc cyanrip read, from its output or its log; $null when it names none.
function Get-CyanripDiscId {
    param([string[]]$Lines)
    $line = $Lines | Select-String '^\s*Disc ?ID:\s+(\S+)' | Select-Object -First 1
    if ($line) { return $line.Matches[0].Groups[1].Value }
    return $null
}

# Track titles for an already-identified disc, used after a rip that had to run without
# MusicBrainz (-N) - typically a resume while the API was down. Looks up the release the
# earlier run chose (RELEASEID in .discid) or, failing that, the disc ID, and picks the
# medium holding this disc. Returns @{ Artist; Album; Tracks } or $null. Never prompts:
# a disc ID that maps to several releases is skipped rather than guessed. -NoQuestions (an
# -Unattended rip, where release 1 is the answer anyway) takes the first, and waits up to
# two minutes for a busy MusicBrainz: nobody is there to look the names up later.
function Get-MusicBrainzTrackTitles {
    param([string]$ReleaseId, [string]$DiscId, [int]$TrackCount, [switch]$NoQuestions)
    $delays = if ($NoQuestions) { @(2, 4, 8, 15, 30, 60) } else { @(2, 4, 8) }
    try {
        if ($ReleaseId) {
            $release = Invoke-MusicBrainzRequest -Uri "https://musicbrainz.org/ws/2/release/$($ReleaseId)?inc=artist-credits+media+recordings+discids&fmt=json" -RetryDelays $delays
        } elseif ($DiscId) {
            $resp = Invoke-MusicBrainzRequest -Uri "https://musicbrainz.org/ws/2/discid/$($DiscId)?inc=artist-credits+recordings&fmt=json" -RetryDelays $delays
            $count = @($resp.releases).Count
            if ($count -eq 0 -or ($count -gt 1 -and -not $NoQuestions)) { return $null }
            $release = $resp.releases[0]
        } else {
            return $null
        }
        return Get-ReleaseDiscTitles -Release $release -DiscId $DiscId -TrackCount $TrackCount
    } catch {
        Write-Log "MusicBrainz track-title lookup failed: $($_.Exception.Message)"
        return $null
    }
}

# The medium of a MusicBrainz release that holds this disc: the one listing the disc ID,
# else the one with the same track count, else the only one. $null when none fits.
function Get-ReleaseDiscMedium {
    param($Release, [string]$DiscId, [int]$TrackCount)
    if (-not $Release) { return $null }
    $media = @($Release.media | Where-Object { $_ })
    $medium = $media | Where-Object { $DiscId -and (@($_.discs | ForEach-Object { $_.id }) -contains $DiscId) } | Select-Object -First 1
    if (-not $medium -and $TrackCount) { $medium = $media | Where-Object { $_.'track-count' -eq $TrackCount } | Select-Object -First 1 }
    if (-not $medium -and $media.Count -eq 1) { $medium = $media[0] }
    return $medium
}

# @{ Artist; Album; Tracks } for this disc from a release fetched with recordings, or $null.
function Get-ReleaseDiscTitles {
    param($Release, [string]$DiscId, [int]$TrackCount)
    $medium = Get-ReleaseDiscMedium -Release $Release -DiscId $DiscId -TrackCount $TrackCount
    if (-not $medium -or -not $medium.tracks) { return $null }
    return @{
        Artist = (@($Release.'artist-credit') | ForEach-Object { $_.name }) -join " / "
        Album  = "$($Release.title)"
        Tracks = @($medium.tracks | ForEach-Object { "$($_.title)" })
    }
}

# ---------- Track-length search (disc ID not in MusicBrainz) ----------
# A disc whose exact ID MusicBrainz does not know is usually another pressing of an album
# it does know: same number of tracks, nearly the same lengths. MusicBrainz searches by the
# disc's TOC (discid/-?toc=...), one request, no key, and inc=recordings brings the names.
# Checked live 2026-12-07: a disc ID that got 404 and a barcode with 0 hits; the TOC search
# offered 6 releases, The Drifters - Saturday Night At The Movies had all 10 tracks within
# 1 s and every other one was 20-28 s off on some track.

# Every track within this many seconds: treat it as the same recording (Enter picks it)
$script:TrackLengthCloseSeconds = 3

# MusicBrainz "toc" value for the disc (first track, last track, lead-out, track offsets)
# from cyanrip -I output: its "MusicBrainz URL" line, else rebuilt from the Start/End LSN
# lines. $null when neither is there (e.g. cyanrip stopped on a MusicBrainz 503).
function Get-DiscTocQuery {
    param([string[]]$CyanripOutput)
    $lines = @($CyanripOutput | ForEach-Object { "$_" -split "`r?`n" })
    $tocPattern = '[?&]toc=(\d+(?:\+\d+){3,})'
    if (($lines -join "`n") -match $tocPattern) { return $Matches[1] }
    $url = Get-MusicBrainzAttachUrl -LogLines $lines
    if ($url -and $url -match $tocPattern) { return $Matches[1] }
    return $null
}

# Releases whose track lengths fit the disc, best fit first. Each row:
# @{ Artist; Album; Year; Country; Tracks; MaxOff; ReleaseId; DiscNum; TotalDiscs }
# (MaxOff = the worst track's difference in whole seconds). Rows with the same artist,
# album and track names are shown once. @() when nothing fits or MusicBrainz did not answer.
# -Request is a seam for tests: param($uri, $retryDelays).
function Find-ReleasesByTrackLengths {
    param(
        [string]$Toc,
        [scriptblock]$Request = { param($u, $d) Invoke-MusicBrainzRequest -Uri $u -RetryDelays $d }
    )
    $parts = @("$Toc" -split '\+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
    if ($parts.Count -lt 4) { return @() }
    $n = $parts[1]
    $offsets = @($parts[3..($parts.Count - 1)])
    if ($offsets.Count -ne $n) { return @() }
    $discSeconds = @(for ($i = 0; $i -lt $n; $i++) {
        $next = if ($i -lt $n - 1) { $offsets[$i + 1] } else { $parts[2] }
        ($next - $offsets[$i]) / 75.0
    })
    try {
        $resp = & $Request "https://musicbrainz.org/ws/2/discid/-?toc=$Toc&inc=artist-credits+recordings&fmt=json" @(2, 4)
    } catch {
        Write-Log "Track-length search failed: $($_.Exception.Message)"
        return @()
    }
    $rows = foreach ($rel in @($resp.releases | Where-Object { $_ })) {
        $media = @($rel.media | Where-Object { $_ })
        foreach ($m in $media) {
            $tracks = @($m.tracks | Where-Object { $_ })
            if ($tracks.Count -ne $n) { continue }
            # A track with no length on MusicBrainz counts as far off
            $diffs = @(for ($i = 0; $i -lt $n; $i++) {
                if ($tracks[$i].length) { [math]::Abs($discSeconds[$i] - $tracks[$i].length / 1000.0) } else { 999 }
            })
            [pscustomobject]@{
                Artist     = Get-ReleaseArtistCredit -Release $rel
                Album      = "$($rel.title)"
                Year       = if ("$($rel.date)" -match '^(\d{4})') { $Matches[1] } else { '' }
                Country    = "$($rel.country)"
                Tracks     = @($tracks | ForEach-Object { "$($_.title)" })
                MaxOff     = [int][math]::Round(($diffs | Measure-Object -Maximum).Maximum)
                SumOff     = ($diffs | Measure-Object -Sum).Sum
                ReleaseId  = "$($rel.id)"
                DiscNum    = if ($m.position) { [int]$m.position } else { 1 }
                TotalDiscs = $media.Count
            }
        }
    }
    $seen = @{}
    $unique = foreach ($row in @($rows | Sort-Object SumOff)) {
        $key = ("$($row.Artist)|$($row.Album)|" + ($row.Tracks -join '|')).ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $row
    }
    return @($unique)
}

# Table lines for the track-length picker (no colours; testable).
function Format-TrackLengthTable {
    param([object[]]$Rows, [int]$Width = 100)
    $Width = [math]::Max(60, $Width)
    # Album gets the room (up to 50); the first-track names keep at least 20
    $albumWidth = [math]::Min(50, $Width - 28 - 20)
    $tracksWidth = $Width - $albumWidth - 28
    $cut = { param($s, $w) $s = "$s"; if ($s.Length -le $w) { $s } else { $s.Substring(0, $w - 3) + '...' } }
    $lines = @(("{0,3}  {1,-$albumWidth}  {2,-4}  {3,-9}  {4}" -f '#', 'Album', 'Year', 'Lengths', 'First tracks'))
    $i = 0
    foreach ($r in $Rows) {
        $i++
        $name = if ($r.Artist) { "$($r.Artist) - $($r.Album)" } else { $r.Album }
        $off = if ($r.MaxOff -le 1) { 'match' } elseif ($r.MaxOff -ge 999) { 'unknown' } else { "$($r.MaxOff)s off" }
        $first = (@($r.Tracks | Select-Object -First 3) -join ' / ')
        $lines += ("{0,3}  {1,-$albumWidth}  {2,-4}  {3,-9}  {4}" -f $i, (& $cut $name $albumWidth), $r.Year, $off, (& $cut $first $tracksWidth))
    }
    return $lines
}

# Shows the best matches and asks which one this disc is. Enter takes row 1 only when its
# track lengths match (every track within $script:TrackLengthCloseSeconds); otherwise Enter
# means none of these. Returns the picked row or $null. -ReadAnswer is a seam for tests.
function Select-TrackLengthMatch {
    param(
        [object[]]$Candidates,
        [int]$Max = 6,
        [scriptblock]$ReadAnswer = { param($p) Read-Host $p }
    )
    $rows = @($Candidates | Select-Object -First $Max)
    if ($rows.Count -eq 0) { return $null }
    $close = $rows[0].MaxOff -le $script:TrackLengthCloseSeconds
    $width = 100
    try { $width = [Console]::WindowWidth - 1 } catch { }
    Show-QuestionHint
    Write-Host "This exact disc is not in MusicBrainz. Albums with the same $(@($rows[0].Tracks).Count) tracks and similar lengths:" -ForegroundColor Cyan
    $lines = Format-TrackLengthTable -Rows $rows -Width $width
    Write-Host $lines[0] -ForegroundColor DarkGray
    for ($i = 1; $i -lt $lines.Count; $i++) {
        $color = if ($rows[$i - 1].MaxOff -le $script:TrackLengthCloseSeconds) { 'Green' } else { 'White' }
        Write-Host $lines[$i] -ForegroundColor $color
    }
    if (-not $close) { Write-Host "  None of them matches every track length - most likely a different album." -ForegroundColor Yellow }
    $range = if ($rows.Count -eq 1) { '1' } else { "1-$($rows.Count)" }
    $prompt = if ($close) { "Pick $range (Enter = 1), or [N] None of these" } else { "Pick $range, or [N] None of these (Enter)" }
    while ($true) {
        $answer = "$(& $ReadAnswer $prompt)".Trim()
        if ($answer -eq '') { if ($close) { return $rows[0] } else { return $null } }
        if ($answer -match '^[Nn]') { return $null }
        if ($answer -match '^\d+$' -and [int]$answer -ge 1 -and [int]$answer -le $rows.Count) { return $rows[[int]$answer - 1] }
        Write-Host "Type a number from $range, N, or press Enter." -ForegroundColor Yellow
    }
}

# Length of an audio file in whole seconds (metaflac for FLAC, else ffprobe), or $null.
function Get-AudioFileSeconds {
    param([string]$Path)
    try {
        if ($Path -like '*.flac' -and (Get-Command metaflac -ErrorAction SilentlyContinue)) {
            $samples = [double](& metaflac --show-total-samples $Path 2>$null)
            $rate = [double](& metaflac --show-sample-rate $Path 2>$null)
            if ($rate -gt 0) { return [int][math]::Round($samples / $rate) }
        }
        if (Get-Command ffprobe -ErrorAction SilentlyContinue) {
            $d = & ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 $Path 2>$null
            if ($d) { return [int][math]::Round([double]$d) }
        }
    } catch { }
    return $null
}

# Titles for "<Album> Disc N" when the disc ID is not on MusicBrainz but another disc of
# the same set is. MusicBrainz often has the whole set with only Disc 1's disc ID attached
# (Pure Guitar Moods, 2026-11-27: Discs 2-4 gave 404, and a name search then tagged Disc 2
# with a different album of the same name). A sibling folder's .discid names the release;
# medium N of it is used only when its track count and EVERY track length (within
# $ToleranceSeconds) match the ripped files.
# Returns @{ Artist; Album; Tracks; ReleaseId; DiscNumber; Source } or $null.
# -Request and -GetSeconds are seams for tests.
function Get-SiblingDiscTitles {
    param(
        [string]$OutputDir,
        [int]$DiscNumber,
        [object[]]$Files,
        [int]$ToleranceSeconds = 2,
        [scriptblock]$Request = { param($u) Invoke-MusicBrainzRequest -Uri $u },
        [scriptblock]$GetSeconds = { param($p) Get-AudioFileSeconds -Path $p }
    )
    $leaf = Split-Path -Leaf $OutputDir
    if (-not $DiscNumber -and $leaf -match '\bDisc\s*(\d+)\s*$') { $DiscNumber = [int]$Matches[1] }
    if (-not $DiscNumber -or -not $Files -or $Files.Count -eq 0) { return $null }
    # Empty for an audiobook's "Disc 2" folder, whose other discs are "Disc 1", "Disc 3" beside it
    $base = $leaf -replace '\s*\bDisc\s*\d+\s*$', ''
    $parent = Split-Path -Parent $OutputDir
    $pattern = '^' + [regex]::Escape($base) + '\s*\bDisc\s*\d+\s*$'

    $releaseIds = @()
    foreach ($dir in @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $pattern -and $_.Name -ne $leaf })) {
        $idFile = Join-Path $dir.FullName '.discid'
        if (-not (Test-Path -LiteralPath $idFile)) { continue }
        foreach ($line in @(Get-Content -LiteralPath $idFile -ErrorAction SilentlyContinue)) {
            if ($line -match '^RELEASEID=([0-9a-fA-F-]{36})\s*$' -and $releaseIds -notcontains $Matches[1]) { $releaseIds += $Matches[1] }
        }
    }
    if ($releaseIds.Count -eq 0) { return $null }

    $sorted = @($Files | Sort-Object { if ($_.BaseName -match '^(\d+)') { [int]$Matches[1] } else { 999 } }, Name)
    $seconds = @($sorted | ForEach-Object { & $GetSeconds $_.FullName })
    if (@($seconds | Where-Object { $null -eq $_ }).Count -gt 0) {
        Write-Log "Sibling disc lookup: could not read every track length; not used"
        return $null
    }

    foreach ($rid in $releaseIds) {
        try {
            $release = & $Request "https://musicbrainz.org/ws/2/release/$($rid)?inc=artist-credits+media+recordings&fmt=json"
        } catch {
            Write-Log "Sibling disc lookup: release $rid failed: $($_.Exception.Message)"
            continue
        }
        $medium = @($release.media) | Where-Object { $_ -and [int]$_.position -eq $DiscNumber } | Select-Object -First 1
        if (-not $medium) { Write-Log "Sibling disc lookup: release $rid has no disc $DiscNumber"; continue }
        $tracks = @($medium.tracks)
        if ($tracks.Count -ne $sorted.Count) {
            Write-Log "Sibling disc lookup: release $rid disc $DiscNumber has $($tracks.Count) tracks, ripped $($sorted.Count)"
            continue
        }
        $mismatch = $false
        for ($i = 0; $i -lt $tracks.Count; $i++) {
            $len = $tracks[$i].length
            if (-not $len -or [math]::Abs(([double]$len / 1000) - $seconds[$i]) -gt $ToleranceSeconds) { $mismatch = $true; break }
        }
        if ($mismatch) { Write-Log "Sibling disc lookup: release $rid disc $DiscNumber track lengths differ"; continue }
        $credit = (@($release.'artist-credit') | ForEach-Object { "$($_.name)$($_.joinphrase)" }) -join ''
        return @{
            Artist     = ConvertFrom-CyanripArtist $credit
            Album      = "$($release.title)"
            Tracks     = @($tracks | ForEach-Object { "$($_.title)" })
            ReleaseId  = $rid
            DiscNumber = $DiscNumber
            Source     = 'MusicBrainz (sibling disc)'
        }
    }
    return $null
}

# MusicBrainz "attach this disc ID to a release" link, built from a cyanrip rip log
# (DiscID line plus each track's Start/End LSN). The TOC is checked by recomputing the
# disc ID from it; $null when the log is incomplete or the IDs differ.
function Get-MusicBrainzAttachUrl {
    param([string[]]$LogLines)
    $idLine = $LogLines | Select-String '^DiscID:\s+(\S+)' | Select-Object -First 1
    if (-not $idLine) { return $null }
    $id = $idLine.Matches[0].Groups[1].Value
    $starts = @($LogLines | Select-String '^\s+Start LSN:\s+(\d+)' | ForEach-Object { [int]$_.Matches[0].Groups[1].Value })
    $ends = @($LogLines | Select-String '^\s+End LSN:\s+(\d+)' | ForEach-Object { [int]$_.Matches[0].Groups[1].Value })
    if ($starts.Count -eq 0 -or $starts.Count -ne $ends.Count -or $starts.Count -gt 99) { return $null }
    $n = $starts.Count
    $offsets = @($starts | ForEach-Object { $_ + 150 })
    $leadOut = $ends[-1] + 1 + 150
    $hex = "{0:X2}{1:X2}{2:X8}" -f 1, $n, $leadOut
    for ($i = 1; $i -le 99; $i++) { $hex += "{0:X8}" -f $(if ($i -le $n) { $offsets[$i - 1] } else { 0 }) }
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $calc = [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::ASCII.GetBytes($hex))).Replace('+', '.').Replace('/', '_').Replace('=', '-')
    if ($calc -cne $id) { return $null }
    return "https://musicbrainz.org/cdtoc/attach?id=$id&tracks=$n&toc=" + ((@(1, $n, $leadOut) + $offsets) -join '+')
}

# Details (artist, media, discs, tracks) for every release cyanrip listed, for the
# release picker. ONE disc ID request returns all of them (checked 2026-11-24: The
# Essential Neil Diamond disc 1, 8 releases, same order, every medium with its discs and
# tracks), instead of one request per release - 8 requests x up to 14 s of 503 retries
# was the slow part. Releases that one request does not cover are fetched one by one
# with a single short retry, and that stops at the first refusal: the picker still works
# without details. Returns a hashtable UUID -> release object.
# -Request is a seam for tests: param($uri, $retryDelays).
function Get-ReleasePickerDetails {
    param(
        [string]$DiscId,
        [string[]]$ReleaseIds,
        [scriptblock]$Request = { param($u, $d) Invoke-MusicBrainzRequest -Uri $u -RetryDelays $d }
    )
    $details = @{}
    if ($DiscId) {
        try {
            $resp = & $Request "https://musicbrainz.org/ws/2/discid/$($DiscId)?inc=artist-credits+recordings&fmt=json" @(2, 4)
            foreach ($rel in @($resp.releases)) { if ($rel -and $rel.id) { $details[$rel.id] = $rel } }
        } catch {
            Write-Log "Release picker: disc ID details lookup failed: $($_.Exception.Message)"
        }
    }
    foreach ($id in $ReleaseIds) {
        if ($details.ContainsKey($id)) { continue }
        try {
            $details[$id] = & $Request "https://musicbrainz.org/ws/2/release/$($id)?inc=artist-credits+media+recordings+discids&fmt=json" @(2)
        } catch {
            Write-Host "  MusicBrainz is busy - carrying on without the rest of the track names." -ForegroundColor DarkGray
            Write-Log "Release picker: details for $id failed, skipping the rest: $($_.Exception.Message)"
            break
        }
    }
    return $details
}

# Generic placeholder names: cyanrip's -N output ("05 - Unknown track"), a bare track
# number, or "05 - Track 05". Anything else carries a real title worth keeping.
function Test-GenericTrackName {
    param([string]$BaseName)
    return $BaseName -match '^\d{1,2}$' -or $BaseName -match '^\d{1,2}\s*-\s*(Track\s*\d+|Unknown track.*)$'
}

# Which disc of a release this is: @{ DiscNum; TotalDiscs }. The medium listing the disc ID,
# else the only medium with this track count. DiscNum is $null when that does not settle it.
function Get-ReleaseDiscPosition {
    param($Release, [string]$DiscId, [int]$TrackCount)
    $media = @($Release.media | Where-Object { $_ })
    $pos = @{ DiscNum = $null; TotalDiscs = $media.Count }
    if ($media.Count -eq 1) { $pos.DiscNum = 1; return $pos }
    $fit = @(0..($media.Count - 1) | Where-Object { $media.Count -and $DiscId -and (@($media[$_].discs | ForEach-Object { $_.id }) -contains $DiscId) })
    if ($fit.Count -eq 0 -and $TrackCount -and $media.Count) { $fit = @(0..($media.Count - 1) | Where-Object { $media[$_].'track-count' -eq $TrackCount }) }
    if ($fit.Count -eq 1) {
        # Barcode search results list the media without a position
        $pos.DiscNum = if ($media[$fit[0]].position) { [int]$media[$fit[0]].position } else { $fit[0] + 1 }
    }
    return $pos
}

# Album, artist, disc number and track names for the disc in the drive. Small lookups come
# first (Get-DiscIdentity); the large one with track names only runs once the disc is
# identified, and the rip goes ahead without it. cyanrip's own full lookup is not used here.
# -Identity / -DetailsRequest are seams for tests.
function Get-DiscMetadata {
    param([string]$DriveLetter, $Identity = $null, [scriptblock]$DetailsRequest = $null)

    Write-Host "Querying disc in drive $DriveLetter..." -ForegroundColor Yellow
    $id = if ($Identity) { $Identity } else { Get-DiscIdentity -DriveLetter $DriveLetter }

    # TrackCount comes from the disc itself, so it is returned even when every lookup fails.
    # A USB connection dropping mid-TOC-read can make cyanrip see far fewer tracks than the
    # disc has (e.g. 2 instead of 13); the pre-rip banner shows it so that can be noticed.
    $result = @{ Album = $null; Artist = $null; DiscNum = $null; TotalDiscs = $null; ReleaseChoice = $null; DiscId = $id.DiscId; ReleaseId = $null; TrackCount = $id.TrackCount }
    if ($id.DiscId) { Write-Log "Disc ID: $($id.DiscId)" }
    # For the track-length search when the disc ID is not found: cyanrip's offline disc
    # read (it holds the track positions) and how the lookups ended
    $result.QueryOutput = $id.RawOutput
    $result.LookupStatus = $id.Status

    if ($id.Status -eq 'nodisc') {
        foreach ($line in $id.RawOutput) { Write-Host $line -ForegroundColor Gray }
        Write-Host "Could not determine disc ID" -ForegroundColor Yellow
        return $result
    }
    if ($id.Status -eq 'busy') {
        Write-Host "MusicBrainz is busy or unreachable - it did not answer the disc ID or barcode lookups." -ForegroundColor Yellow
        Write-Log "Disc lookup: MusicBrainz did not answer"
        return $result
    }
    if ($id.Status -eq 'unknown') {
        Write-Host "This disc is not in MusicBrainz." -ForegroundColor Yellow
        Write-Log "Disc lookup: disc ID and barcode not in MusicBrainz"
        return $result
    }

    $releases = @($id.Releases)

    # Found by barcode only: good enough for the names, but MusicBrainz does not link this
    # disc to the release, so there is no release ID to keep and nothing for cyanrip's -R.
    if ($id.ByBarcode) {
        $release = $releases[0]
        $pos = Get-ReleaseDiscPosition -Release $release -TrackCount $id.TrackCount
        $label = (@((Get-ReleaseArtistCredit -Release $release), "$($release.title)") | Where-Object { $_ }) -join ' - '
        Write-Host "Found via $($id.Source): $label" -ForegroundColor Green
        Write-Log "Disc identified via $($id.Source): $label (disc ID $($id.DiscId))"
        if ($pos.TotalDiscs -gt 1 -and -not $pos.DiscNum) {
            # Without the disc number, every disc of the set would share one folder
            Write-Host "  It has $($pos.TotalDiscs) discs and this could be any of them - include the disc in the name, e.g. `"$($release.title) Disc 2`"." -ForegroundColor Yellow
            return $result
        }
        $result.Album = "$($release.title)"
        $result.Artist = ConvertFrom-CyanripArtist (Get-ReleaseArtistCredit -Release $release)
        $result.DiscNum = $pos.DiscNum
        $result.TotalDiscs = $pos.TotalDiscs
        return $result
    }

    # Track names (the large request). Optional: a refusal costs seconds, not the album.
    Write-Host "Disc found in MusicBrainz ($($releases.Count) release$(if ($releases.Count -ne 1) { 's' })) - fetching track names..." -ForegroundColor Gray
    $detailArgs = @{ DiscId = $id.DiscId; ReleaseIds = @($releases | ForEach-Object { $_.id }) }
    if ($DetailsRequest) { $detailArgs.Request = $DetailsRequest }
    $details = Get-ReleasePickerDetails @detailArgs

    # Every release as a table row: the picker when there are several, and a one-row table
    # when there is only one, so the release used is seen before the rip starts (2026-12-05:
    # Voodoo Child had a single match and it was used without showing what it was).
    $pickRows = @(for ($i = 0; $i -lt $releases.Count; $i++) {
        $rel = $releases[$i]
        # This disc's medium, not always the first (disc 2 of a set)
        $source = if ($details[$rel.id]) { $details[$rel.id] } else { $rel }
        $medium = Get-ReleaseDiscMedium -Release $source -DiscId $id.DiscId -TrackCount $id.TrackCount
        $names = @(if ($medium) { $medium.tracks | Where-Object { $_ } })
        [pscustomobject]@{
            Number  = $i + 1
            Artist  = "$(Get-ReleaseArtistCredit -Release $rel)"
            Album   = "$($rel.title)"
            Country = "$($rel.country)"
            Year    = if ("$($rel.date)" -match '^(\d{4})') { $Matches[1] } else { "" }
            Tracks  = if ($medium) { "$($medium.'track-count')" } else { "" }
            First   = if ($names.Count -gt 0) { "$($names[0].title)" } else { "" }
            Last    = if ($names.Count -gt 0) { "$($names[-1].title)" } else { "" }
            Notes   = "$($rel.disambiguation)"
            TrackKey = (@($names | ForEach-Object { "$($_.title)" }) -join "`n")
        }
    })
    # Look-alike releases (same tracks; only punctuation or country differ) are one row
    $groups = @(Group-LookalikeReleases -Rows $pickRows)
    $consoleWidth = 120
    try { if ($Host.UI.RawUI.WindowSize.Width -gt 40) { $consoleWidth = $Host.UI.RawUI.WindowSize.Width - 1 } } catch { }
    $releaseTable = @(Format-ReleaseTable -Rows $groups -MaxWidth $consoleWidth)
    $showReleaseTable = {
        foreach ($line in $releaseTable) {
            $colour = if ($line.Kind -eq 'border') { 'DarkGray' } elseif ($line.Kind -eq 'heading') { 'Cyan' } elseif ($line.Kind -eq 'common') { 'Gray' } else { 'White' }
            Write-Host $line.Text -ForegroundColor $colour
        }
    }

    $selected = 0
    $merged = $groups.Count -lt $releases.Count
    $mergedNote = "Releases with the same tracks that differ only in punctuation or country are shown once."
    if ($groups.Count -eq 1) {
        if ($releases.Count -eq 1) {
            Write-Host "Release found in MusicBrainz:" -ForegroundColor Cyan
        } else {
            Write-Host "Release found in MusicBrainz ($($releases.Count) look-alike releases with the same tracks - no need to choose):" -ForegroundColor Cyan
        }
        & $showReleaseTable
        $selected = $groups[0].Index
    }
    if ($groups.Count -gt 1) {
        Show-QuestionHint
        Write-Host "Multiple releases found. Select one:" -ForegroundColor Cyan
        if ($merged) { Write-Host "  $mergedNote" -ForegroundColor DarkGray }
        & $showReleaseTable
        Write-Host ""
        while ($true) {
            $choice = Read-Host "Enter release number (1-$($groups.Count))"
            if ($choice -match '^\d{1,4}$' -and [int]$choice -ge 1 -and [int]$choice -le $groups.Count) { break }
            Write-Host "Invalid choice. Please enter a number between 1 and $($groups.Count)" -ForegroundColor Yellow
        }
        $selected = $groups[[int]$choice - 1].Index
        Write-Host "Selected release $([int]$choice)" -ForegroundColor Green
    }
    if ($releases.Count -gt 1) {
        # cyanrip lists the releases in MusicBrainz's order, so its -R argument is the
        # release's own position there, not the row number shown
        $result.ReleaseChoice = "$($selected + 1)"
        if ($merged) { Write-Log "Release picker: look-alike releases merged; using cyanrip release $($selected + 1) of $($releases.Count)" }
    }

    $release = $releases[$selected]
    $result.Album = ConvertTo-PlainPunctuation "$($release.title)"
    $result.ReleaseId = $release.id
    $credit = Get-ReleaseArtistCredit -Release $release
    if (-not $credit) { $credit = Get-ReleaseArtistCredit -Release $details[$release.id] }
    if (-not $credit) { $credit = $id.Artist }
    # "[unknown]" (no album artist) is filed under Various; see ConvertFrom-CyanripArtist.
    $result.Artist = ConvertFrom-CyanripArtist $credit
    $pos = Get-ReleaseDiscPosition -Release $release -DiscId $id.DiscId -TrackCount $id.TrackCount
    $result.DiscNum = $pos.DiscNum
    $result.TotalDiscs = $pos.TotalDiscs

    # Keep this disc's track names: if cyanrip's own lookup then gets a 503 at rip time, the
    # rip runs with -N and these name the files.
    $titles = Get-ReleaseDiscTitles -Release $details[$release.id] -DiscId $id.DiscId -TrackCount $id.TrackCount
    if ($titles -and $titles.Tracks.Count -gt 0) {
        $result.Titles = $titles
        $result.TitlesSource = "MusicBrainz"
    } else {
        # cyanrip would make the same large request at the start of the rip
        $script:MbFullLookupFailed = $true
        Write-Host "  Track names come later: MusicBrainz again after the rip, else CDDB / search-metadata.ps1 / Mp3tag." -ForegroundColor Gray
    }
    Write-Log "Disc identified via $($id.Source): $($result.Artist) - $($result.Album) (release $($result.ReleaseId), track names: $([bool]$titles))"
    return $result
}

function Test-DriveReady {
    param([string]$Path)

    # Extract the drive letter from the path (e.g., "E:" from "E:\Music\Album")
    $driveLetter = [System.IO.Path]::GetPathRoot($Path)
    if (-not $driveLetter) {
        return @{ Ready = $false; Drive = "Unknown"; Message = "Could not determine drive letter from path: $Path" }
    }

    # Normalize drive letter (remove trailing backslash for display)
    $driveDisplay = $driveLetter.TrimEnd('\')

    # Check if the drive exists and is ready
    try {
        $drive = Get-PSDrive -Name $driveDisplay.TrimEnd(':') -ErrorAction Stop
        if ($drive) {
            # Additional check: try to access the drive root
            if (Test-Path -LiteralPath $driveLetter -ErrorAction SilentlyContinue) {
                return @{ Ready = $true; Drive = $driveDisplay; Message = "Drive is ready" }
            } else {
                return @{ Ready = $false; Drive = $driveDisplay; Message = "Destination drive $driveDisplay is not ready - please ensure the drive is connected and mounted" }
            }
        }
    } catch {
        return @{ Ready = $false; Drive = $driveDisplay; Message = "Destination drive $driveDisplay is not ready - please ensure the drive is connected and mounted" }
    }

    return @{ Ready = $false; Drive = $driveDisplay; Message = "Destination drive $driveDisplay is not ready - please ensure the drive is connected and mounted" }
}

function Write-Log {
    param([string]$Message)
    if ($script:LogFile) {
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        $entry = "[$timestamp] $Message"
        Add-Content -LiteralPath $script:LogFile -Value $entry
    }
}

# Splits text into pieces no longer than -Width, breaking at a space when there is one in
# the second half of the piece (a long word is cut hard).
function Split-CellText {
    param([string]$Text, [int]$Width)
    $Text = "$Text"
    if ($Width -lt 1 -or $Text.Length -le $Width) { return ,@($Text) }
    $pieces = [System.Collections.Generic.List[string]]::new()
    while ($Text.Length -gt $Width) {
        $cut = $Text.LastIndexOf(' ', $Width)
        if ($cut -lt [int]($Width / 2)) { $cut = $Width }
        $pieces.Add($Text.Substring(0, $cut).TrimEnd())
        $Text = $Text.Substring($cut).TrimStart()
    }
    if ($Text) { $pieces.Add($Text) }
    return ,@($pieces)
}

# The "Multiple releases found" list as a bordered ASCII table (2026-12-05: one long line per
# release was hard to compare). -Rows have Number, Artist, Album, Country, Year, Tracks,
# First, Last, Notes. A column whose value is the same on every row (artist, album, first /
# last track, usually) is said once above the table instead, one line each. #, Country,
# Year and Tracks are always columns; a column empty on every row is dropped. Long cells
# wrap within their column so the table fits -MaxWidth. Returns lines: Kind = common / border / heading
# / row, and Text.
function Format-ReleaseTable {
    param([object[]]$Rows = @(), [int]$MaxWidth = 120)
    $Rows = @($Rows | Where-Object { $_ })
    $cols = @(
        @{ Key = 'Number';  Head = '#';           Fixed = $true;  Common = $null }
        @{ Key = 'Artist';  Head = 'Artist';      Fixed = $false; Common = 'Artist' }
        @{ Key = 'Album';   Head = 'Album';       Fixed = $false; Common = 'Album' }
        @{ Key = 'Country'; Head = 'Country';     Fixed = $true;  Common = $null }
        @{ Key = 'Year';    Head = 'Year';        Fixed = $true;  Common = $null }
        @{ Key = 'Tracks';  Head = 'Tracks';      Fixed = $true;  Common = $null }
        @{ Key = 'First';   Head = 'First track'; Fixed = $false; Common = 'First track' }
        @{ Key = 'Last';    Head = 'Last track';  Fixed = $false; Common = 'Last track' }
        @{ Key = 'Notes';   Head = 'Notes';       Fixed = $false; Common = $null }
    )
    $lines = [System.Collections.Generic.List[object]]::new()
    $add = { param($kind, $text) $lines.Add([pscustomobject]@{ Kind = $kind; Text = $text }) }
    $common = [System.Collections.Generic.List[string]]::new()
    $shown = @(foreach ($c in $cols) {
        $values = @($Rows | ForEach-Object { "$($_.($c.Key))".Trim() })
        $distinct = @($values | Sort-Object -Unique)
        if (@($values | Where-Object { $_ }).Count -eq 0) { continue }
        if ($c.Key -eq 'Number' -and $Rows.Count -eq 1) { continue }   # one release: nothing to pick
        if ($c.Common -and $Rows.Count -gt 1 -and $distinct.Count -eq 1) { $common.Add("$($c.Common): $($distinct[0])"); continue }
        $width = (@($values + $c.Head) | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum
        @{ Key = $c.Key; Head = $c.Head; Fixed = $c.Fixed; Width = [int]$width }
    })
    foreach ($c in $common) { & $add 'common' "  $c" }
    # "| " + cells joined by " | " + " |" = sum of widths + 3 per column + 1
    $total = { (@($shown | ForEach-Object { $_.Width }) | Measure-Object -Sum).Sum + 3 * $shown.Count + 1 }
    while ((& $total) -gt $MaxWidth) {
        $widest = @($shown | Where-Object { -not $_.Fixed -and $_.Width -gt [math]::Max(12, $_.Head.Length) } | Sort-Object { $_.Width } -Descending | Select-Object -First 1)
        if ($widest.Count -eq 0) { break }
        $widest[0].Width--
    }
    $border = '+' + (($shown | ForEach-Object { '-' * ($_.Width + 2) }) -join '+') + '+'
    $fmt = { param([string[]]$cells) '| ' + (@(for ($k = 0; $k -lt $shown.Count; $k++) { $cells[$k].PadRight($shown[$k].Width) }) -join ' | ') + ' |' }
    & $add 'border' $border
    & $add 'heading' (& $fmt @($shown | ForEach-Object { $_.Head }))
    & $add 'border' $border
    foreach ($r in $Rows) {
        $pieces = @(foreach ($c in $shown) { ,(Split-CellText -Text "$($r.($c.Key))".Trim() -Width $c.Width) })
        $height = (@($pieces | ForEach-Object { $_.Count }) | Measure-Object -Maximum).Maximum
        for ($h = 0; $h -lt $height; $h++) {
            & $add 'row' (& $fmt @(foreach ($p in $pieces) { if ($h -lt $p.Count) { "$($p[$h])" } else { '' } }))
        }
    }
    & $add 'border' $border
    return @($lines)
}

# Typographic punctuation as plain ASCII: an ellipsis character as three full stops, curly
# quotes as straight ones, en/em dashes as hyphens, non-breaking spaces as spaces. MusicBrainz
# often has the same release twice, once with each (2026-12-05: Rod Stewart "Still the
# Same... Great Rock Classics of Our Time", GB with "..." and XE with the ellipsis character).
function ConvertTo-PlainPunctuation {
    param([string]$Text)
    if (-not $Text) { return $Text }
    $t = $Text.Replace([string][char]0x2026, '...')
    foreach ($c in 0x2018, 0x2019, 0x201A, 0x2032) { $t = $t.Replace([char]$c, [char]"'") }
    foreach ($c in 0x201C, 0x201D, 0x201E, 0x2033) { $t = $t.Replace([char]$c, [char]'"') }
    foreach ($c in 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015, 0x2212) { $t = $t.Replace([char]$c, [char]'-') }
    foreach ($c in 0x00A0, 0x2007, 0x202F) { $t = $t.Replace([char]$c, [char]' ') }
    return $t
}

# Releases that are the same album for ripping purposes - same artist, same title once the
# punctuation is plain, same tracks on this disc - become one row: countries joined
# ("GB, XE"), earliest year, notes joined. Rows need Number (cyanrip's 1-based release
# number), Artist, Album, Country, Year, Tracks, Notes and TrackKey (this disc's track
# titles, one per line; empty = not known, never merged). Returns one row per group with
# Album in plain punctuation, Number renumbered 1..n, Index = the 0-based release to use
# (the one already written in plain punctuation if there is one, else the first) and
# Members = the cyanrip numbers it stands for.
function Group-LookalikeReleases {
    param([object[]]$Rows = @())
    $norm = { param($v) ((ConvertTo-PlainPunctuation "$v") -replace '\s+', ' ').Trim().ToLowerInvariant() }
    $groups = [ordered]@{}
    foreach ($r in @($Rows | Where-Object { $_ })) {
        $key = if ("$($r.TrackKey)".Trim()) {
            (& $norm $r.Artist) + '|' + (& $norm $r.Album) + '|' + "$($r.Tracks)" + '|' + (& $norm $r.TrackKey)
        } else { "#$($r.Number)" }
        if (-not $groups.Contains($key)) { $groups[$key] = [System.Collections.Generic.List[object]]::new() }
        $groups[$key].Add($r)
    }
    $n = 0
    return @(foreach ($members in $groups.Values) {
        $n++
        $plain = @($members | Where-Object { "$($_.Album)" -ceq (ConvertTo-PlainPunctuation "$($_.Album)") })
        $rep = if ($plain.Count -gt 0) { $plain[0] } else { $members[0] }
        $years = @($members | ForEach-Object { "$($_.Year)" } | Where-Object { $_ } | Sort-Object)
        [pscustomobject]@{
            Number  = $n
            Artist  = ConvertTo-PlainPunctuation "$($rep.Artist)"
            Album   = ConvertTo-PlainPunctuation "$($rep.Album)"
            Country = (@($members | ForEach-Object { "$($_.Country)".Trim() } | Where-Object { $_ } | Select-Object -Unique) -join ', ')
            Year    = if ($years.Count -gt 0) { $years[0] } else { '' }
            Tracks  = "$($rep.Tracks)"
            First   = ConvertTo-PlainPunctuation "$($rep.First)"
            Last    = ConvertTo-PlainPunctuation "$($rep.Last)"
            Notes   = (@($members | ForEach-Object { "$($_.Notes)".Trim() } | Where-Object { $_ } | Select-Object -Unique) -join '; ')
            Index   = [int]$rep.Number - 1
            Members = @($members | ForEach-Object { [int]$_.Number })
        }
    })
}

# Shown before any interactive prompt so the user knows input is still
# needed and does not walk away thinking the script has stalled. Called
# once per prompt block (outside retry-on-bad-input loops so it does
# not spam).
function Show-QuestionHint {
    Write-Host ""
    Write-Host "[ A few more questions to answer... ]" -ForegroundColor Yellow
}

function Write-Timestamp {
    param([string]$Label)
    $ts = Get-Date -Format "dd/MM/yyyy HH:mm:ss"
    Write-Host "  [$ts] $Label" -ForegroundColor DarkGray
}

# Builds an eBay UK sold-listings search URL for the ripped album, so a -CheckEbayPrice
# rip can print a link the user clicks to see what copies of the physical disc have
# actually sold for. Buy It Now only, "Very Good" condition or better (LH_ItemCondition=4),
# UK sellers/location only (LH_PrefLoc=1), sold listings only (LH_Sold=1) - matches the
# exact filter combination the user already uses manually on ebay.co.uk.
function Get-EbaySoldListingsUrl {
    param([string]$Artist, [string]$Album)
    $query = if ($Artist) { "$Artist $Album CD album" } else { "$Album CD album" }
    $encodedQuery = [System.Web.HttpUtility]::UrlEncode($query)
    return "https://www.ebay.co.uk/sch/i.html?_nkw=$encodedQuery&_sacat=0&_from=R40&LH_BIN=1&LH_ItemCondition=4&LH_PrefLoc=1&rt=nc&LH_Sold=1"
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
    # --- coffee (bottom, short) ---
    & $row $cup[0] 'DarkYellow' "" 'White'
    & $row $cup[1] 'DarkYellow' "Enjoyed this? A coffee keeps the tools coming!" 'White'
    & $row $cup[2] 'DarkYellow' ">> https://buymeacoffee.com/stephenbeale" 'Yellow'
    & $row $cup[3] 'DarkYellow' "" 'White'
    & $blank
    Write-Host "  $bl$hz$br" -ForegroundColor DarkGray
    Write-Host ""
}

# ========== ACCURATERIP PARSING ==========
function Parse-AccurateRipResults {
    param([string]$Output)

    $result = @{
        DbStatus = "unknown"        # found, not found, error, mismatch, disabled
        TracksVerified = -1          # -1 = not available
        TracksTotal = -1
        TracksPartial = 0
        TrackDetails = @()           # array of per-track results
    }

    # Disc-level status
    if ($Output -match 'AccurateRip:\s+(found|not found|error|mismatch|disabled)') {
        $result.DbStatus = $Matches[1]
    }

    # Finish report summary
    if ($Output -match 'Tracks ripped accurately: (\d+)/(\d+)') {
        $result.TracksVerified = [int]$Matches[1]
        $result.TracksTotal = [int]$Matches[2]
    }
    if ($Output -match 'Tracks ripped partially accurately: (\d+)/(\d+)') {
        $result.TracksPartial = [int]$Matches[1]
    }

    # Per-track details (parse v1/v2 lines)
    $trackNum = 0
    foreach ($line in ($Output -split "`n")) {
        if ($line -match '^\s+Track\s+(\d+)') {
            $trackNum = [int]$Matches[1]
        }
        if ($line -match '^\s{4}Accurip (v1|v2):\s+([0-9A-Fa-f]{8})\s+\(accurately ripped, confidence (\d+)\)') {
            $result.TrackDetails += @{
                Track = $trackNum
                Version = $Matches[1]
                Checksum = $Matches[2]
                Confidence = [int]$Matches[3]
                Status = "accurate"
            }
        }
        elseif ($line -match '^\s{4}Accurip (v1|v2):\s+([0-9A-Fa-f]{8})\s+\(not found') {
            $result.TrackDetails += @{
                Track = $trackNum
                Version = $Matches[1]
                Checksum = $Matches[2]
                Confidence = 0
                Status = "not found"
            }
        }
    }

    return $result
}

# ========== DATA ERROR DETECTION ==========
function Parse-TrackDataErrors {
    param([string]$Output)

    $errorTracks = @()
    $currentTrack = 0

    foreach ($line in ($Output -split "`n")) {
        # Track header line (e.g. "Track  3" or "Track 03")
        if ($line -match '^\s*Track\s+(\d+)') {
            $currentTrack = [int]$Matches[1]
        }

        # Detect data/read error indicators on track lines
        # cyanrip reports errors like: "error", "read error", "SCSI error", "skip", "dropped"
        # Exclude "Ripping errors: 0" — cyanrip prints this for every track even when there are no errors
        if ($currentTrack -gt 0 -and $line -notmatch 'Ripping errors:\s*0' -and $line -match '(read error|SCSI error|data error|cdio error|rip(ping)? error|I/O error|dropped|skipped sector|unrecoverable error)') {
            if ($errorTracks -notcontains $currentTrack) {
                $errorTracks += $currentTrack
            }
        }

        # Also detect error counts in track completion lines (e.g. "errors: 5")
        if ($currentTrack -gt 0 -and $line -match 'errors?:\s*(\d+)' -and [int]$Matches[1] -gt 0) {
            if ($errorTracks -notcontains $currentTrack) {
                $errorTracks += $currentTrack
            }
        }
    }

    return $errorTracks | Sort-Object
}

# ========== CDDB FALLBACK ==========
function Search-CDDB {
    param(
        [string]$CyanripOutput,
        [string]$AlbumName = "",
        [string]$ArtistName = ""
    )

    $genre = $null
    $matchDiscId = $null
    $numTracks = 0

    # Try 1: TOC-based lookup from cyanrip output
    $trackStarts = @()
    $leadOut = $null

    foreach ($line in ($CyanripOutput -split "`n")) {
        if ($line -match 'Track\s+\d+:\s+start\s+(\d+)') {
            $trackStarts += [int]$Matches[1]
        }
        if ($line -match 'Lead-?out:\s*(\d+)') {
            $leadOut = [int]$Matches[1]
        }
    }

    if ($trackStarts.Count -gt 0 -and $null -ne $leadOut) {
        $numTracks = $trackStarts.Count

        # Compute CDDB disc ID - offsets include 150-frame lead-in
        $cddbOffsets = $trackStarts | ForEach-Object { $_ + 150 }
        $leadOutCddb = $leadOut + 150

        # Sum digits of each track's start second
        $digitSum = 0
        foreach ($offset in $cddbOffsets) {
            $seconds = [math]::Floor($offset / 75)
            while ($seconds -gt 0) {
                $digitSum += $seconds % 10
                $seconds = [math]::Floor($seconds / 10)
            }
        }

        $totalSeconds = [math]::Floor($leadOutCddb / 75) - [math]::Floor($cddbOffsets[0] / 75)
        $discId = (($digitSum % 0xFF) -shl 24) -bor ($totalSeconds -shl 8) -bor $numTracks
        $discIdHex = $discId.ToString("x8")

        # Query gnudb.org
        $offsetsStr = ($cddbOffsets | ForEach-Object { $_.ToString() }) -join "+"
        $totalSecs = [math]::Floor($leadOutCddb / 75)

        $queryUrl = "http://gnudb.gnudb.org/~cddb/cddb.cgi?cmd=cddb+query+$discIdHex+$numTracks+$offsetsStr+$totalSecs&hello=user+host+RipAudio+1.0&proto=6"

        try {
            $queryResponse = Invoke-WebRequest -Uri $queryUrl -TimeoutSec 10 -UseBasicParsing
            $queryText = $queryResponse.Content

            if ($queryText -match '^200\s+(\S+)\s+(\S+)') {
                $genre = $Matches[1]
                $matchDiscId = $Matches[2]
            } elseif ($queryText -match '^21[01]') {
                # Multiple/inexact matches - take first
                $lines = $queryText -split "`n"
                foreach ($qline in $lines[1..($lines.Length-1)]) {
                    if ($qline -match '^\s*(\S+)\s+(\S+)\s+(.+)' -and $qline.Trim() -ne '.') {
                        $genre = $Matches[1]
                        $matchDiscId = $Matches[2]
                        break
                    }
                }
            }
        } catch {}
    }

    # Try 2: Text search fallback (if TOC lookup didn't find anything)
    if (-not $genre -and $AlbumName) {
        $searchTerm = if ($ArtistName) { "$ArtistName $AlbumName" } else { $AlbumName }
        $searchEncoded = [System.Web.HttpUtility]::UrlEncode($searchTerm)
        $albumUrl = "http://gnudb.gnudb.org/~cddb/cddb.cgi?cmd=cddb+album+$searchEncoded&hello=user+host+RipAudio+1.0&proto=6"

        try {
            $albumResponse = Invoke-WebRequest -Uri $albumUrl -TimeoutSec 10 -UseBasicParsing
            $albumText = $albumResponse.Content

            if ($albumText -match '^21[01]') {
                $lines = $albumText -split "`n"
                foreach ($aline in $lines[1..($lines.Length-1)]) {
                    if ($aline -match '^\s*(\S+)\s+(\S+)\s+(.+)' -and $aline.Trim() -ne '.') {
                        $genre = $Matches[1]
                        $matchDiscId = $Matches[2]
                        break
                    }
                }
            }
        } catch {}
    }

    if (-not $genre -or -not $matchDiscId) {
        return $null
    }

    # Read full CDDB entry
    $readUrl = "http://gnudb.gnudb.org/~cddb/cddb.cgi?cmd=cddb+read+$genre+$matchDiscId&hello=user+host+RipAudio+1.0&proto=6"

    try {
        $readResponse = Invoke-WebRequest -Uri $readUrl -TimeoutSec 10 -UseBasicParsing
        $readText = $readResponse.Content
    } catch {
        return $null
    }

    # Parse DTITLE=Artist / Album (may span multiple lines)
    $cddbArtist = ""
    $cddbAlbum = ""
    $dtitleParts = @()
    foreach ($line in ($readText -split "`n")) {
        if ($line -match '^DTITLE=(.*)') {
            $dtitleParts += $Matches[1].Trim()
        }
    }
    $dtitle = $dtitleParts -join ""
    if ($dtitle -match '^(.+?)\s*/\s*(.+)$') {
        $cddbArtist = $Matches[1].Trim()
        $cddbAlbum = $Matches[2].Trim()
    } else {
        $cddbAlbum = $dtitle.Trim()
    }

    # Parse TTITLE0=Track Title (may span multiple lines with same key)
    $trackTitles = @{}
    foreach ($line in ($readText -split "`n")) {
        if ($line -match '^TTITLE(\d+)=(.*)') {
            $trackNum = [int]$Matches[1]
            $title = $Matches[2].Trim()
            if ($trackTitles.ContainsKey($trackNum)) {
                $trackTitles[$trackNum] += $title
            } else {
                $trackTitles[$trackNum] = $title
            }
        }
    }

    # Build ordered track list
    $trackCount = if ($numTracks -gt 0) { $numTracks } else { ($trackTitles.Keys | Measure-Object -Maximum).Maximum + 1 }
    $tracks = @()
    for ($i = 0; $i -lt $trackCount; $i++) {
        if ($trackTitles.ContainsKey($i)) {
            $tracks += $trackTitles[$i]
        } else {
            $tracks += "Track $("{0:D2}" -f ($i + 1))"
        }
    }

    return @{
        Artist = $cddbArtist
        Album = $cddbAlbum
        Tracks = $tracks
    }
}

# ========== QUEUE FUNCTIONS ==========
$script:QueueFilePath = "C:\Music\rip-queue.json"
$script:QueueLockPath = "C:\Music\rip-queue.lock"

function Add-ToQueue {
    param(
        [string]$Album,
        [string]$Artist,
        [string]$Format,
        [int]$Bitrate = 0
    )

    $entry = @{
        Album = $Album
        Artist = $Artist
        Format = $Format
        Quality = $Bitrate
        QueuedAt = (Get-Date -Format "o")
    }

    # File locking for concurrent safety (same pattern as ripdisc)
    $retryCount = 0
    $maxRetries = 10
    $lockAcquired = $false

    while (-not $lockAcquired -and $retryCount -lt $maxRetries) {
        try {
            $lockStream = [System.IO.File]::Open($script:QueueLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            $lockAcquired = $true
        } catch {
            $retryCount++
            Start-Sleep -Milliseconds 500
        }
    }

    if (-not $lockAcquired) {
        Write-Host "WARNING: Could not acquire lock file - writing without lock" -ForegroundColor Red
    }

    try {
        if (Test-Path -LiteralPath $script:QueueFilePath) {
            $queue = Get-Content -LiteralPath $script:QueueFilePath -Raw | ConvertFrom-Json
            if ($queue -isnot [System.Array]) { $queue = @($queue) }
        } else {
            $queue = @()
        }

        $queue += $entry
        $queue | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $script:QueueFilePath -Encoding UTF8

        return $queue.Count
    } finally {
        if ($lockStream) { $lockStream.Close() }
        Remove-Item -LiteralPath $script:QueueLockPath -Force -ErrorAction SilentlyContinue
    }
}

function Read-QueueFile {
    if (-not (Test-Path -LiteralPath $script:QueueFilePath)) {
        return @()
    }

    $queue = Get-Content -LiteralPath $script:QueueFilePath -Raw | ConvertFrom-Json
    if ($null -eq $queue) { return @() }
    if ($queue -isnot [System.Array]) { $queue = @($queue) }
    return $queue
}

function Remove-FromQueue {
    param([object]$Entry)

    $retryCount = 0
    $maxRetries = 10
    $lockAcquired = $false

    while (-not $lockAcquired -and $retryCount -lt $maxRetries) {
        try {
            $lockStream = [System.IO.File]::Open($script:QueueLockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            $lockAcquired = $true
        } catch {
            $retryCount++
            Start-Sleep -Milliseconds 500
        }
    }

    if (-not $lockAcquired) {
        Write-Host "WARNING: Could not acquire lock file - removing without lock" -ForegroundColor Red
    }

    try {
        if (Test-Path -LiteralPath $script:QueueFilePath) {
            $queue = Get-Content -LiteralPath $script:QueueFilePath -Raw | ConvertFrom-Json
            if ($null -eq $queue) { return }
            if ($queue -isnot [System.Array]) { $queue = @($queue) }

            # Remove the matching entry (match by Album + Artist + QueuedAt)
            $queue = @($queue | Where-Object {
                $_.Album -ne $Entry.Album -or $_.Artist -ne $Entry.Artist -or $_.QueuedAt -ne $Entry.QueuedAt
            })

            if ($queue.Count -eq 0) {
                Remove-Item -LiteralPath $script:QueueFilePath -Force -ErrorAction SilentlyContinue
            } else {
                $queue | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $script:QueueFilePath -Encoding UTF8
            }
        }
    } finally {
        if ($lockStream) { $lockStream.Close() }
        Remove-Item -LiteralPath $script:QueueLockPath -Force -ErrorAction SilentlyContinue
    }
}

# ========== PARAMETER VALIDATION ==========
if ($Queue -and $ProcessQueue) {
    Write-Host "ERROR: -Queue and -ProcessQueue are mutually exclusive" -ForegroundColor Red
    exit 1
}
# Note: -album is now optional — disc metadata will be auto-discovered if not provided

# ========== CONFIGURATION ==========

# ========== CYANRIP PREFLIGHT ==========
# Fail fast if cyanrip isn't resolvable, before any drive/folder prompts. Without this the
# script asks every question, then dies at STEP 1 with a raw CommandNotFoundException
# (seen 2026-10-04: cyanrip.exe vanished from its winget package folder, leaving only a
# renamed trz*.tmp copy). -Queue only adds to the queue file, so it doesn't need cyanrip.
if (-not $Queue -and -not (Get-Command cyanrip -ErrorAction SilentlyContinue)) {
    Write-Host "ERROR: cyanrip was not found on PATH." -ForegroundColor Red
    $cyanripPkgDir = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages\cyanreg.cyanrip_Microsoft.Winget.Source_8wekyb3d8bbwe"
    if ((Test-Path -LiteralPath $cyanripPkgDir) -and -not (Test-Path -LiteralPath (Join-Path $cyanripPkgDir "cyanrip.exe"))) {
        Write-Host "  The winget package folder exists but has no cyanrip.exe:" -ForegroundColor Yellow
        Write-Host "    $cyanripPkgDir" -ForegroundColor Yellow
        Write-Host "  An interrupted upgrade/uninstall can leave the exe renamed to trz*.tmp there." -ForegroundColor Yellow
    }
    Write-Host "  Fix: winget install --id cyanreg.cyanrip --force   (then open a new terminal)" -ForegroundColor Yellow
    exit 1
}

# ========== DRIVE DISCOVERY ==========
# Query optical drives and busy state once - used for auto-detect, explicit -Drive
# validation, and the drive listing shown either way (mirrors ripdisc's MakeMKV drive list:
# drive letter, model, disc label, busy state, and an arrow on the selected drive).
$opticalDrives = @(Get-CimInstance Win32_CDROMDrive -ErrorAction SilentlyContinue | Where-Object { $_.Drive })

# Which drive letters are currently busy with another cyanrip rip, read from the real
# running process command lines rather than trusted from the user - this is what makes a
# hard block possible instead of just a warning the user could click past.
$busyDriveLetters = @()
foreach ($proc in (Get-Process -Name "cyanrip" -ErrorAction SilentlyContinue)) {
    try {
        $cmdLine = (Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.Id)" -ErrorAction SilentlyContinue).CommandLine
        # -cmatch: cyanrip's -d (drive) and -D (output directory) flags are case-distinct;
        # a case-insensitive match here would find -D's directory argument instead.
        if ($cmdLine -cmatch '-d\s+(\S+)') {
            # Capture into its own variable before checking it further - $Matches is a single
            # global variable, and a second -match inline (e.g. on this same capture) would
            # silently overwrite it and discard what was just captured.
            $rawDriveArg = $Matches[1]
            $busyDriveLetters += if ($rawDriveArg -match ':$') { $rawDriveArg } else { "${rawDriveArg}:" }
        }
    } catch {
        # Best-effort - an unreadable command line just means this process isn't counted as busy
    }
}

# ========== DRIVE CLAIMS ==========
# cyanrip only starts after the prompts, metadata lookup and countdown, so a rip that has
# just picked a drive did not show as busy, and a second rip started straight after would
# pick the same drive (user, 2026-11-27: "often I have to wait for the next one to start").
# The drive is now claimed the moment it is picked: one small file per drive letter holding
# the owner's process id and start time. The claim is removed in a finally block (runs on
# exit, errors and Ctrl+C); a claim whose process is gone, or is a different process
# reusing the id, is stale and ignored. ripdisc reads the same files.
$script:DriveClaimDir = Join-Path $env:LOCALAPPDATA 'RipTools\drive-claims'

function Get-ProcessStartStamp {
    param([int]$ProcessId)
    try { return (Get-Process -Id $ProcessId -ErrorAction Stop).StartTime.ToString('o') } catch { return $null }
}

# Hashtable "F:" -> @{ Pid; Album; Claimed; Tool } of live claims held by OTHER processes.
# Stale claims are deleted. -GetStamp is a seam for tests.
function Get-DriveClaims {
    param(
        [string]$Dir = $script:DriveClaimDir,
        [int]$Self = $PID,
        [scriptblock]$GetStamp = { param($id) Get-ProcessStartStamp -ProcessId $id }
    )
    $claims = @{}
    if (-not (Test-Path -LiteralPath $Dir)) { return $claims }
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Filter '*.claim' -File -ErrorAction SilentlyContinue)) {
        $c = @{}
        foreach ($line in @(Get-Content -LiteralPath $f.FullName -ErrorAction SilentlyContinue)) {
            if ($line -match '^(\w+)=(.*)$') { $c[$Matches[1]] = $Matches[2] }
        }
        $ownerId = 0
        if (-not [int]::TryParse("$($c.Pid)", [ref]$ownerId)) { continue }
        if ($ownerId -eq $Self) { continue }
        $stamp = & $GetStamp $ownerId
        if (-not $stamp -or $stamp -ne $c.ProcessStart) {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
            continue
        }
        $claims["$($f.BaseName.ToUpper()):"] = @{ Pid = $ownerId; Album = $c.Album; Claimed = $c.Claimed; Tool = $c.Tool }
    }
    return $claims
}

function Set-DriveClaim {
    param([string]$DriveLetter, [string]$Album = '', [string]$Dir = $script:DriveClaimDir)
    try {
        if (-not (Test-Path -LiteralPath $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
        $path = Join-Path $Dir ("{0}.claim" -f $DriveLetter.TrimEnd(':').ToUpper())
        Set-Content -LiteralPath $path -Encoding UTF8 -Value @(
            "Pid=$PID", "ProcessStart=$(Get-ProcessStartStamp -ProcessId $PID)",
            "Claimed=$(Get-Date -Format 'HH:mm')", "Tool=ripaudio", "Album=$Album")
    } catch {
        # Best effort: without the claim the drive is still protected once cyanrip starts.
    }
}

# Removes the claim only if this process owns it.
function Remove-DriveClaim {
    param([string]$DriveLetter, [string]$Dir = $script:DriveClaimDir)
    if (-not $DriveLetter) { return }
    $path = Join-Path $Dir ("{0}.claim" -f $DriveLetter.TrimEnd(':').ToUpper())
    try {
        if ((Test-Path -LiteralPath $path) -and (Select-String -LiteralPath $path -Pattern "^Pid=$PID$" -Quiet)) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

$script:DriveClaims = Get-DriveClaims
foreach ($claimed in $script:DriveClaims.Keys) {
    if ($busyDriveLetters -notcontains $claimed) { $busyDriveLetters += $claimed }
}

# Disc label (volume label) for a drive, if a disc is present and Windows can read one -
# shown in the listing the same way ripdisc shows the disc name in brackets per drive.
# Audio CDs (CDDA) have no filesystem at all, so Windows always reports the generic
# "Audio CD" here regardless of what's actually on the disc - there is no real per-disc
# label to read, unlike a DVD/data disc's ISO9660/UDF volume name. Get-QuickDiscIdentity
# below is what tries to do better than that specific generic case.
function Get-RipAudioDiscLabel {
    param([string]$DriveLetter)
    try {
        $vol = Get-Volume -DriveLetter ($DriveLetter.TrimEnd(':')) -ErrorAction Stop
        if ($vol.FileSystemLabel) { return $vol.FileSystemLabel }
    } catch { }
    return $null
}

# Bounded, silent MusicBrainz-backed disc identification for the generic "Audio CD" case -
# runs `cyanrip -I -N` (reads the disc, no network), then one small disc ID request - as a real Process rather than the `&` operator
# so it can be killed on timeout. Async output reads are started before WaitForExit, not
# after, so a chatty child can't deadlock on a full pipe buffer while nothing is draining it.
# Returns "Artist - Album", "Album" alone, or $null on timeout/failure/no match - callers
# fall back to the existing generic label on $null, so a slow or unreachable MusicBrainz
# never blocks drive discovery, just skips the enhancement.
function Get-QuickDiscIdentity {
    param([string]$DriveLetter, [int]$TimeoutSeconds = 5)
    $cyanripCmd = Get-Command cyanrip -ErrorAction SilentlyContinue
    if (-not $cyanripCmd) { return $null }
    try {
        $psi = [System.Diagnostics.ProcessStartInfo]::new($cyanripCmd.Source)
        $psi.Arguments = "-I -N -d $DriveLetter -s 0"
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $exited = $proc.WaitForExit($TimeoutSeconds * 1000)
        if (-not $exited) {
            try { $proc.Kill() } catch { }
            return $null
        }
        $combined = "$($stdoutTask.Result)`n$($stderrTask.Result)"
        $id = Get-DiscIdentity -CyanripOutput @($combined -split "`r?`n") -Quick -Request {
            param($u, $d) Invoke-MusicBrainzRequest -Uri $u -RetryDelays $d -TimeoutSec 5
        }
        if ($id.Status -ne 'found') { return $null }
        $album = "$($id.Releases[0].title)"
        $artist = ConvertFrom-CyanripArtist (Get-ReleaseArtistCredit -Release $id.Releases[0])
        if ($album -and $artist) { return "$artist - $album" }
        if ($album) { return $album }
        return $null
    } catch {
        return $null
    }
}

# The drive to rip without asking, when there is more than one: the first free drive with
# an audio CD in it, else the only free drive. $null when that is not clear (no audio CD and
# several free drives, or none free) - then the user picks. Returns
# @{ Drive; OtherAudio } (OtherAudio = the other free drives holding an audio CD).
# -LabelOf is a seam for tests: param($letter) -> volume label.
function Select-AutoAudioDrive {
    param(
        [object[]]$Drives,
        [string[]]$BusyLetters = @(),
        [scriptblock]$LabelOf = { param($l) Get-RipAudioDiscLabel -DriveLetter $l }
    )
    $free = @($Drives | Where-Object { $_ -and $BusyLetters -notcontains $_.Drive })
    if ($free.Count -eq 0) { return $null }
    $audio = @($free | Where-Object { (& $LabelOf $_.Drive) -eq 'Audio CD' })
    if ($audio.Count -gt 0) { return @{ Drive = $audio[0]; OtherAudio = @($audio | Select-Object -Skip 1) } }
    if ($free.Count -eq 1) { return @{ Drive = $free[0]; OtherAudio = @() } }
    return $null
}

# Formats one drive listing line: letter, model, disc label if any, busy/free state.
# $Selected marks the drive with an arrow, matching ripdisc's "<--" convention.
function Write-DriveListLine {
    param($DriveInfo, [bool]$Selected = $false)
    $discLabel = Get-RipAudioDiscLabel -DriveLetter $DriveInfo.Drive
    $isBusy = $busyDriveLetters -contains $DriveInfo.Drive
    if ($discLabel -eq 'Audio CD' -and -not $isBusy) {
        # Only worth the lookup cost on the uninformative generic label - a real label
        # (e.g. a DVD's volume name) is already useful, and a busy drive shouldn't be
        # queried at all (it's mid-rip; don't risk contending with that read).
        $quickIdentity = Get-QuickDiscIdentity -DriveLetter $DriveInfo.Drive
        if ($quickIdentity) { $discLabel = $quickIdentity }
    }
    $labelText = if ($discLabel) { " [$discLabel]" } else { "" }
    $claim = $script:DriveClaims[$DriveInfo.Drive]
    $busyText = if ($claim) {
        $what = if ($claim.Album) { $claim.Album } else { "starting" }
        " (BUSY - $($claim.Tool) in another window since $($claim.Claimed): $what)"
    } elseif ($isBusy) { " (BUSY - rip in progress)" } else { "" }
    $marker = if ($Selected) { " <--" } else { "" }
    $color = if ($isBusy) { "DarkRed" } else { "White" }
    Write-Host "  $($DriveInfo.Drive) - $($DriveInfo.Name)$labelText$busyText$marker" -ForegroundColor $color
}

if (-not $Drive) {
    # Auto-detect CD/optical drive
    if ($opticalDrives.Count -eq 0) {
        Write-Host "ERROR: No optical drive detected. Use -Drive to specify the drive letter." -ForegroundColor Red
        exit 1
    } elseif ($opticalDrives.Count -eq 1) {
        $onlyDrive = $opticalDrives[0]
        if ($busyDriveLetters -contains $onlyDrive.Drive) {
            Write-Host "ERROR: $($onlyDrive.Drive) ($($onlyDrive.Name)) is busy - another rip is already using it (or has just claimed it)." -ForegroundColor Red
            Write-Host "Wait for that rip to finish, or free up the drive before retrying." -ForegroundColor Yellow
            exit 1
        }
        $Drive = $onlyDrive.Drive
        Write-Host "Detected optical drive:" -ForegroundColor Gray
        Write-DriveListLine -DriveInfo $onlyDrive -Selected $true
    } else {
        # Take the next free drive with an audio CD without asking (Select-AutoAudioDrive).
        # With more audio CDs free, offer the others for 10 s; Enter or no answer = this one.
        $auto = Select-AutoAudioDrive -Drives $opticalDrives -BusyLetters $busyDriveLetters
        if ($auto) {
            Write-Host "Optical drives:" -ForegroundColor Cyan
            for ($i = 0; $i -lt $opticalDrives.Count; $i++) {
                Write-Host -NoNewline "  $($i + 1): " -ForegroundColor White
                Write-DriveListLine -DriveInfo $opticalDrives[$i] -Selected ($opticalDrives[$i].Drive -eq $auto.Drive.Drive)
            }
            $Drive = $auto.Drive.Drive
            if ($auto.OtherAudio.Count -gt 0) {
                $otherNums = @($auto.OtherAudio | ForEach-Object { "$([array]::IndexOf(@($opticalDrives | ForEach-Object { $_.Drive }), $_.Drive) + 1)" })
                $pickedKey = Read-ChoiceWithTimeout -Prompt "Ripping $Drive - type $($otherNums -join '/') for another audio CD" -Keys $otherNums -Default "$Drive" -Seconds 10
                if ($otherNums -contains $pickedKey) { $Drive = $opticalDrives[[int]$pickedKey - 1].Drive }
            }
            Write-Host "Using $Drive (next free drive with an audio CD; -Drive picks another)" -ForegroundColor Green
            Write-Log "Drive picked automatically: $Drive"
        }
    }
    if (-not $Drive -and $opticalDrives.Count -gt 1) {
        Write-Host "Multiple optical drives detected:" -ForegroundColor Cyan
        for ($i = 0; $i -lt $opticalDrives.Count; $i++) {
            Write-Host -NoNewline "  $($i + 1): " -ForegroundColor White
            Write-DriveListLine -DriveInfo $opticalDrives[$i]
        }
        $driveChoice = $null
        while (-not $driveChoice) {
            $input = Read-Host "Select drive (1-$($opticalDrives.Count))"
            if ($input -match '^\d+$' -and [int]$input -ge 1 -and [int]$input -le $opticalDrives.Count) {
                $candidate = $opticalDrives[[int]$input - 1]
                if ($busyDriveLetters -contains $candidate.Drive) {
                    Write-Host "$($candidate.Drive) is busy - another rip is already using it (or has just claimed it). Choose a different drive." -ForegroundColor Red
                    continue
                }
                $Drive = $candidate.Drive
                $driveChoice = $Drive
            } else {
                Write-Host "Invalid selection. Enter a number between 1 and $($opticalDrives.Count)" -ForegroundColor Yellow
            }
        }
    }
} else {
    # -Drive was passed explicitly - validate it against the drives Windows actually sees,
    # and against which drives are currently busy with another cyanrip rip, rather than
    # trusting it blindly. Without this: a stale/mistyped drive letter sails straight through
    # to cyanrip's misleading "disc may be damaged" error, and a busy drive collides with
    # another rip already using the same physical hardware.
    $explicitDriveLetter = if ($Drive -match ':$') { $Drive } else { "${Drive}:" }
    $matchedDrive = $opticalDrives | Where-Object { $_.Drive -eq $explicitDriveLetter } | Select-Object -First 1

    if ($matchedDrive -and ($busyDriveLetters -contains $explicitDriveLetter)) {
        Write-Host "ERROR: $explicitDriveLetter ($($matchedDrive.Name)) is busy - another rip is already using it (or has just claimed it)." -ForegroundColor Red
        Write-Host "Optical drives right now:" -ForegroundColor Yellow
        foreach ($d in $opticalDrives) { Write-DriveListLine -DriveInfo $d -Selected ($d.Drive -eq $explicitDriveLetter) }
        Write-Host "Wait for that rip to finish, or re-run with a different -Drive." -ForegroundColor Yellow
        exit 1
    } elseif ($matchedDrive) {
        # Show every detected drive, not just the matched one - matches the shape of the
        # busy/not-found error paths right below (and ripdisc's own drive listing), so an
        # explicit -Drive doesn't hide other drives the user might have meant instead.
        Write-Host "Optical drives detected:" -ForegroundColor Cyan
        foreach ($d in $opticalDrives) { Write-DriveListLine -DriveInfo $d -Selected ($d.Drive -eq $explicitDriveLetter) }
    } elseif ($opticalDrives.Count -gt 0) {
        # WMI saw at least one real optical drive, just not this one - a reliable signal
        # that the requested letter is wrong, so fail fast with the actual options instead
        # of letting cyanrip produce a misleading "disc may be damaged" error a minute later.
        Write-Host "ERROR: $explicitDriveLetter is not a recognised optical drive on this machine." -ForegroundColor Red
        Write-Host "Optical drives actually detected:" -ForegroundColor Yellow
        foreach ($d in $opticalDrives) { Write-DriveListLine -DriveInfo $d }
        Write-Host "Re-run with one of the drive letters above, or omit -Drive to auto-detect / choose interactively." -ForegroundColor Yellow
        exit 1
    } elseif ($busyDriveLetters -contains $explicitDriveLetter) {
        # WMI's Win32_CDROMDrive enumeration returned nothing at all (can happen transiently
        # for some external/USB drives), so there's no drive model/label to show - but busy
        # detection doesn't depend on that list at all (it reads running cyanrip process
        # command lines directly), so it can and does still hard-block here.
        Write-Host "ERROR: $explicitDriveLetter is busy - another rip is already using it (or has just claimed it)." -ForegroundColor Red
        Write-Host "Wait for that rip to finish, or re-run with a different -Drive." -ForegroundColor Yellow
        exit 1
    } else {
        # No positive evidence the requested drive is wrong (WMI just didn't enumerate any
        # optical drives right now) and it's confirmed not busy - warn rather than block.
        Write-Host "WARNING: No optical drives detected via WMI right now - continuing with -Drive $explicitDriveLetter as given. If this fails, double-check the drive letter." -ForegroundColor Yellow
    }
}

# Normalize -Drive (add colon if missing)
$driveLetter = if ($Drive -match ':$') { $Drive } else { "${Drive}:" }

# Claim the drive now, before any prompt, so a rip started in another window straight
# after this one sees it as busy. Released in the finally block at the end of the script.
# -Queue only records metadata and never touches the drive.
$script:ClaimedDrive = $null
if (-not $Queue) {
    Set-DriveClaim -DriveLetter $driveLetter
    $script:ClaimedDrive = $driveLetter
}
try { # released in the matching finally at the end of the script

# Audio CDs always report the volume label "Audio CD"; any other label means a DVD or
# data disc, i.e. probably the wrong drive (-Drive E with the CD in G:). Without this
# the mistake only surfaced after every prompt, as cyanrip's "Unable to open device".
# Warn-and-confirm rather than block: enhanced CDs carry a real label but still hold
# audio. No label (empty or unreadable drive) is left to the later checks. Skipped in
# -Queue/-ProcessQueue, where the disc is inserted later per entry.
if (-not $Queue -and -not $ProcessQueue) {
    $selectedDiscLabel = Get-RipAudioDiscLabel -DriveLetter $driveLetter
    if ($selectedDiscLabel -and $selectedDiscLabel -ne 'Audio CD') {
        Write-Host "`nWARNING: the disc in $driveLetter is labelled '$selectedDiscLabel', not 'Audio CD' - it looks like a DVD or data disc." -ForegroundColor Yellow
        Write-Log "Drive $driveLetter disc label is '$selectedDiscLabel', expected 'Audio CD'"
        $labelChoice = Read-Host "Rip from $driveLetter anyway? (y/N)"
        if ($labelChoice -notmatch '^[Yy]') {
            if ($Unattended) { Stop-Aborted "the disc in $driveLetter is '$selectedDiscLabel', not a music CD." }
            Write-Host "Aborted. Re-run with -Drive set to the drive holding the audio CD." -ForegroundColor Yellow
            Enable-ConsoleClose
            exit 0
        }
    }
}

# ========== OUTPUT DRIVE SELECTION ==========
# Ask which drive to write ripped albums to when -OutputDrive wasn't passed, then
# validate it's actually ready before proceeding - previously this silently defaulted
# to the system drive with no check until deep into Step 1, after the entire disc
# metadata discovery / multiple-release / MusicBrainz flow had already run, so a bad
# or disconnected output drive only surfaced after several other questions were answered.
# Skipped in -Queue (just queues metadata, doesn't touch a drive yet) and -ProcessQueue
# (unattended batch run) - both keep the old silent system-drive default, matching how
# other interactive prompts are skipped in those modes elsewhere in this script.
$outputDrivePromptable = -not $Queue -and -not $ProcessQueue

if (-not $OutputDrive) {
    if ($outputDrivePromptable) {
        $defaultOutputDrive = $env:SystemDrive
        Show-QuestionHint
        $outputDriveInput = Read-Host "Output drive (Enter for default: $defaultOutputDrive)"
        $OutputDrive = if ($outputDriveInput) { $outputDriveInput.Trim() } else { $defaultOutputDrive }
    } else {
        $OutputDrive = $env:SystemDrive
        Write-Host "Output drive defaulting to: $OutputDrive" -ForegroundColor Gray
    }
}

# Normalize and validate before proceeding - an -OutputDrive passed explicitly, entered
# interactively above, or defaulted is checked here rather than trusted blindly. Reuses
# Test-DriveReady (the same check Step 1 already runs against the full album path) against
# the bare drive root.
$outputDriveLetter = if ($OutputDrive -match ':$') { $OutputDrive } else { "${OutputDrive}:" }
$outputDriveCheck = Test-DriveReady -Path "$outputDriveLetter\"
while (-not $outputDriveCheck.Ready) {
    Write-Host "ERROR: $($outputDriveCheck.Message)" -ForegroundColor Red
    if (-not $outputDrivePromptable) {
        exit 1
    }
    Show-QuestionHint
    $outputDriveInput = Read-Host "Enter a different output drive (or Ctrl+C to abort)"
    if (-not $outputDriveInput) { continue }
    $candidate = $outputDriveInput.Trim()
    $outputDriveLetter = if ($candidate -match ':$') { $candidate } else { "${candidate}:" }
    $outputDriveCheck = Test-DriveReady -Path "$outputDriveLetter\"
}
$OutputDrive = $outputDriveLetter
Write-Host "Output drive: $outputDriveLetter - ready" -ForegroundColor Green

# Validate format parameter (supports comma-separated for multiple formats, e.g. "flac,mp3")
$validFormats = @("flac", "mp3", "opus", "aac", "wav", "alac")
$lossyFormats = @("mp3", "opus", "aac")
$formatList = $format -split ',' | ForEach-Object { $_.Trim() }
$primaryFormat = $formatList[0]

if (-not $ProcessQueue) {
    foreach ($f in $formatList) {
        if ($f -notin $validFormats) {
            Write-Host "ERROR: Invalid format '$f'. Valid formats: $($validFormats -join ', ')" -ForegroundColor Red
            exit 1
        }
    }
}

# Validate quality parameter
if ($Quality -gt 0) {
    $hasLossy = ($formatList | Where-Object { $_ -in $lossyFormats }).Count -gt 0
    if (-not $ProcessQueue -and -not $hasLossy) {
        Write-Host "ERROR: -Quality only applies to lossy formats ($($lossyFormats -join ', ')), not '$format'" -ForegroundColor Red
        exit 1
    }
    if ($Quality -lt 32 -or $Quality -gt 320) {
        Write-Host "ERROR: -Quality must be between 32 and 320 (kbps)" -ForegroundColor Red
        exit 1
    }
}

# ========== QUEUE MODE: ADD TO QUEUE ==========
if ($Queue) {
    foreach ($f in $formatList) {
        if ($f -notin $validFormats) {
            Write-Host "ERROR: Invalid format '$f'. Valid formats: $($validFormats -join ', ')" -ForegroundColor Red
            exit 1
        }
    }

    $queueDir = Split-Path $script:QueueFilePath -Parent
    if (!(Test-Path -LiteralPath $queueDir)) { New-Item -ItemType Directory -Path $queueDir -Force | Out-Null }

    $totalJobs = Add-ToQueue -Album $album -Artist $artist -Format $format -Bitrate $Quality

    $queueLabel = if ($artist) { "$artist - $album" } else { $album }
    Write-Host "`n========================================" -ForegroundColor Magenta
    Write-Host "QUEUED!" -ForegroundColor Green
    Write-Host "========================================" -ForegroundColor Magenta
    Write-Host "  Album:  $album" -ForegroundColor White
    if ($artist) {
        Write-Host "  Artist: $artist" -ForegroundColor White
    }
    $formatDisplay = $format
    if ($Quality -gt 0) { $formatDisplay += " @ ${Quality}kbps" }
    Write-Host "  Format: $formatDisplay" -ForegroundColor White
    Write-Host "  Total jobs in queue: $totalJobs" -ForegroundColor Cyan
    Write-Host "========================================`n" -ForegroundColor Magenta
    $host.UI.RawUI.WindowTitle = "$queueLabel - QUEUED"
    exit 0
}

# ========== PROCESSING LOOP ==========
$script:IsProcessingQueue = $ProcessQueue.IsPresent
$queueStats = @{ Processed = 0; Failed = 0; Skipped = 0 }
$script:CddbResult = $null

do {
    # Reset per-album state
    $script:CompletedSteps = @()
    $script:CurrentStep = $null
    $script:CddbResult = $null
    $script:DiscoveryTitles = $null
    $script:ReleaseChoice = $null
    $script:KnownDiscId = $null
    $script:KnownReleaseId = $null
    $script:ResumeTrackList = $null
    $script:MetadataSource = "MusicBrainz"
    $script:CoverArtSource = ""
    $script:SkipRip = $false
    # Reset here (not just before use at their point of computation) so the SkipRip
    # branch - which skips straight past cyanrip and never reaches those checks - still
    # starts each album with empty arrays in -ProcessQueue's multi-album loop, rather
    # than the new "COMPLETE WITH WARNINGS" banner gate below reading a previous
    # album's stale corrupt/skipped/data-error counts against a clean album.
    $script:CorruptTracks = @()
    $script:SkippedTracks = @()
    $script:DataErrorTracks = @()
    $script:MissingTracks = @()
    $script:DiscTrackTotal = $null
    $itemFailed = $false

    if ($script:IsProcessingQueue) {
        # Re-read queue each iteration to pick up concurrent additions
        $queue = Read-QueueFile
        if ($queue.Count -eq 0) {
            Write-Host "`nQueue is empty!" -ForegroundColor Green
            break
        }

        $currentEntry = $queue[0]
        $entryLabel = if ($currentEntry.Artist) { "$($currentEntry.Artist) - $($currentEntry.Album)" } else { $currentEntry.Album }

        Write-Host "`n========================================" -ForegroundColor Magenta
        Write-Host "QUEUE: $($queue.Count) album(s) remaining" -ForegroundColor Magenta
        Write-Host "Next: $entryLabel" -ForegroundColor White
        Write-Host "========================================" -ForegroundColor Magenta

        $queuePrompt = Read-Host "Insert disc for [$entryLabel], press Enter to continue (S to skip, Q to quit)"
        if ($queuePrompt -match '^[Ss]') {
            Remove-FromQueue -Entry $currentEntry
            $queueStats.Skipped++
            continue
        }
        if ($queuePrompt -match '^[Qq]') {
            break
        }

        # Override variables from queue entry
        $album = $currentEntry.Album
        $artist = $currentEntry.Artist
        $format = if ($currentEntry.Format) { $currentEntry.Format } else { "flac" }
        $Quality = if ($currentEntry.Quality) { [int]$currentEntry.Quality } else { 0 }
        $formatList = $format -split ',' | ForEach-Object { $_.Trim() }
        $primaryFormat = $formatList[0]

        # Validate format from queue entry
        $invalidQueueFormat = $formatList | Where-Object { $_ -notin $validFormats } | Select-Object -First 1
        if ($invalidQueueFormat) {
            Write-Host "ERROR: Invalid format '$invalidQueueFormat' in queue entry for $entryLabel. Skipping." -ForegroundColor Red
            Remove-FromQueue -Entry $currentEntry
            $queueStats.Failed++
            continue
        }
    }

try { # try block wraps main processing - catch handles ProcessQueue failures

# ========== DISC METADATA DISCOVERY ==========
# When -album is not provided and not in ProcessQueue mode, auto-discover from disc
$script:ReleaseChoice = $null
$script:TrackLengthMatch = $null
if (-not $album -and -not $script:IsProcessingQueue) {
    Write-Timestamp "Disc metadata discovery started"
    $discMeta = Get-DiscMetadata -DriveLetter $driveLetter

    # Disc ID not in MusicBrainz (or no answer for it): look for the album by its track
    # lengths before asking for a name (see Find-ReleasesByTrackLengths).
    if ($discMeta -and -not $discMeta.Album -and -not $discMeta.ReleaseChoice) {
        $toc = Get-DiscTocQuery -CyanripOutput $discMeta.QueryOutput
        if (-not $toc) {
            # cyanrip stopped before printing the track positions (MusicBrainz 503):
            # read them again without the network
            $toc = Get-DiscTocQuery -CyanripOutput @(Invoke-CyanripQuery -Arguments @("-I", "-N", "-d", $driveLetter, "-s", "0"))
        }
        if ($toc) {
            Write-Host "Searching MusicBrainz for albums with the same track lengths..." -ForegroundColor Yellow
            $lengthMatches = @(Find-ReleasesByTrackLengths -Toc $toc)
            Write-Log "Track-length search: $($lengthMatches.Count) candidate(s) for TOC $toc"
            $pick = if ($lengthMatches.Count -gt 0) { Select-TrackLengthMatch -Candidates $lengthMatches } else { $null }
            if ($pick) {
                $discMeta.Album = $pick.Album
                $discMeta.Artist = ConvertFrom-CyanripArtist $pick.Artist
                $discMeta.TotalDiscs = $pick.TotalDiscs
                $discMeta.DiscNum = $pick.DiscNum
                $discMeta.Titles = @{ Artist = $pick.Artist; Album = $pick.Album; Tracks = @($pick.Tracks) }
                $discMeta.TitlesSource = "MusicBrainz track lengths"
                # cyanrip's own lookup would fail on this disc ID: rip with -N and name the
                # files from these titles afterwards
                $script:TrackLengthMatch = $pick
                Write-Log "Track-length match picked: $($pick.Artist) - $($pick.Album) (release $($pick.ReleaseId), worst track $($pick.MaxOff)s off)"
                if ($discMeta.DiscId) {
                    $n = @($pick.Tracks).Count
                    Write-Host "  To add this disc to that album on MusicBrainz (needs a login), so the next rip finds it straight away:" -ForegroundColor Gray
                    Write-Host "  https://musicbrainz.org/cdtoc/attach?id=$($discMeta.DiscId)&tracks=$n&toc=$toc" -ForegroundColor Cyan
                }
            } elseif ($lengthMatches.Count -eq 0) {
                Write-Host "No album with these track lengths either." -ForegroundColor Yellow
            }
        }
    }

    # Keep a release the user already picked even if the rest of discovery failed,
    # otherwise cyanrip re-prompts for it after the "no more inputs" banner.
    if ($discMeta -and $discMeta.Titles) {
        # Track names found before the rip (the picked MusicBrainz release, or gnudb)
        $script:DiscoveryTitles = $discMeta.Titles
        $script:DiscoveryTitles.Source = $discMeta.TitlesSource
    }
    if ($discMeta -and $discMeta.ReleaseChoice) {
        $script:ReleaseChoice = $discMeta.ReleaseChoice
    }

    if ($discMeta -and $discMeta.Album) {
        $album = $discMeta.Album

        # For multi-disc albums with >1 disc, append "Disc N" - unless -Disc already
        # gives this disc a "Disc N" folder inside the album's.
        if ($Audiobook) {
            # Its disc has a folder of its own; a typed disc number wins
            if ($discMeta.TotalDiscs -and $discMeta.TotalDiscs -gt 1) {
                if (-not $script:SetDisc -and $discMeta.DiscNum) { $script:SetDisc = $discMeta.DiscNum }
                if (-not $TotalDiscs) { $TotalDiscs = [math]::Min(99, $discMeta.TotalDiscs) }
            }
        } elseif ($script:SetDisc -eq 0 -and $discMeta.TotalDiscs -and $discMeta.TotalDiscs -gt 1 -and $discMeta.DiscNum) {
            $album = "$album Disc $($discMeta.DiscNum)"
        }

        if ($discMeta.Artist) {
            $artist = $discMeta.Artist
        }

        # Display detected metadata
        $detectedLabel = if ($artist) { "$artist - $album" } else { $album }
        if ($discMeta.TotalDiscs -and $discMeta.TotalDiscs -gt 1) {
            $detectedLabel += " (Disc $($discMeta.DiscNum) of $($discMeta.TotalDiscs))"
        }
        Write-Host "Detected: $detectedLabel" -ForegroundColor Green
        Write-Timestamp "Disc metadata discovery complete"
    } else {
        # Discovery failed — prompt user for album name
        Write-Host "`nCould not auto-detect disc metadata." -ForegroundColor Yellow
        Write-Host "Type the album name and the rip goes ahead - the name only sets the folder." -ForegroundColor Yellow
        Write-Host "Track names can be fixed after the rip (CDDB, search-metadata.ps1, Mp3tag)." -ForegroundColor Gray
        $album = Read-Host "Album name (required)"
        if (-not $album -and $discMeta -and $discMeta.Album) { $album = $discMeta.Album }
        if (-not $album) {
            Write-Host "ERROR: Album name is required." -ForegroundColor Red
            exit 1
        }
        $artistInput = Read-Host "Artist name (optional, press Enter to skip)"
        if ($artistInput) {
            $artist = $artistInput
        }
    }
}

# Sanitize a name (album, artist, version suffix) for use as a directory name.
# 1. Round-trip it through the Windows ANSI code page, with best-fit. cyanrip gets its
#    arguments in that code page, so any character outside it reaches cyanrip changed:
#    seen live 2026-11-25, "J to tha L<U+2010>O!" (MusicBrainz's Unicode hyphen) reached
#    cyanrip as "L-O!", cyanrip ripped into that folder, and the check found the folder we
#    named empty. After the round trip both sides use the same name. This covers U+2013 /
#    U+2014 dashes too (the earlier fix for those only); a character with no best fit
#    becomes "?" and is removed below.
# 2. Remove illegal Windows path characters, dots (trailing dots make NTFS silently rename
#    the folder) and hyphens. Collapse multiple spaces and trim.
function ConvertTo-SafeFolderName {
    param([string]$Name)
    if (-not $Name) { return "" }
    $ansi = $Name -replace '[\u2010-\u2015\u2212]', '-'
    try {
        $enc = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)
        $ansi = $enc.GetString($enc.GetBytes($ansi))
    } catch { }
    return (($ansi -replace '[\\/:*?"<>|.-]', '') -replace '\s+', ' ').Trim()
}
$safeAlbum = ConvertTo-SafeFolderName $album
$safeArtist = ConvertTo-SafeFolderName $artist

# Build output directory path
# Format: E:\Music\{Artist}\{Album}\ or E:\Music\{Album}\ if no artist (see Get-AlbumFolder)
$finalOutputDir = Get-AlbumFolder -OutputDrive $outputDriveLetter -OutputFolder $OutputFolder -SafeArtist $safeArtist -SafeAlbum $safeAlbum -Audiobook:$Audiobook -Disc $script:SetDisc

# Deletes the empty files a rip that saved nothing leaves behind; they would make the next try
# stop at "already there". Only when no file in the folder holds sound. A cue or log with
# something in it goes only when that same failed rip wrote it (not older than its empty
# tracks). A file another rip is writing cannot be deleted, so it stays.
function Remove-EmptyRipFiles {
    param([string]$Folder, [switch]$AndFolder)
    if (-not (Test-Path -LiteralPath $Folder)) { return }
    $kinds = '.flac', '.mp3', '.opus', '.m4a', '.wav', '.aac', '.cue', '.log'
    $files = @(Get-ChildItem -LiteralPath $Folder -File -Force -ErrorAction SilentlyContinue)
    if ($files | Where-Object { $_.Length -gt 0 -and $_.Extension -in $kinds -and $_.Extension -notin '.cue', '.log' }) { return }
    $failed = $files | Where-Object { $_.Length -eq 0 -and $_.Extension -in $kinds -and $_.Extension -notin '.cue', '.log' } | Sort-Object CreationTime | Select-Object -First 1
    $empty = @($files | Where-Object { $_.Extension -in $kinds -and ($_.Length -eq 0 -or ($failed -and $_.CreationTime -ge $failed.CreationTime.AddMinutes(-1))) })
    foreach ($f in $empty) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
    if ($empty.Count -gt 0) {
        Write-Host "Removed $($empty.Count) leftover file(s) of a rip that saved nothing." -ForegroundColor Gray
        Write-Log "Removed $($empty.Count) leftover file(s) of a rip that saved nothing: $Folder"
    }
    if ($AndFolder -and -not (Get-ChildItem -LiteralPath $Folder -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $Folder -ErrorAction SilentlyContinue }
}
Remove-EmptyRipFiles $finalOutputDir

# ========== DUPLICATE VERSION CHECK ==========
# If output directory already exists with audio files, offer to add a version suffix
# (e.g. "Limited Edition", "Import", "Remaster") to create a separate folder.
if ((Test-Path -LiteralPath $finalOutputDir) -and -not $script:IsProcessingQueue) {
    $formatExtMap = @{ "flac" = "*.flac"; "mp3" = "*.mp3"; "opus" = "*.opus"; "aac" = "*.m4a"; "wav" = "*.wav"; "alac" = "*.m4a" }
    $hasAudioFiles = $false
    foreach ($fmt in $formatList) {
        $ext = $formatExtMap[$fmt]
        if ($ext -and (Get-ChildItem -LiteralPath $finalOutputDir -Filter $ext -ErrorAction SilentlyContinue | Select-Object -First 1)) {
            $hasAudioFiles = $true
            break
        }
    }

    if ($hasAudioFiles) {
        Show-QuestionHint
        Write-Host "========================================" -ForegroundColor Yellow
        Write-Host "ALBUM FOLDER ALREADY EXISTS" -ForegroundColor Yellow
        Write-Host "========================================" -ForegroundColor Yellow
        Write-Host "`n  $finalOutputDir" -ForegroundColor White
        Write-Host "`nIs this a different version of the same album?" -ForegroundColor Cyan
        Write-Host "  [1] Yes - add a version suffix (e.g. Limited Edition, Import, Remaster)" -ForegroundColor Yellow
        Write-Host "  [2] No  - continue (resume/overwrite options will follow)" -ForegroundColor Yellow

        $versionChoice = Read-ExistingFolderChoice -Count 2 -Folder $finalOutputDir

        if ($versionChoice -eq '1') {
            $suffix = $null
            while (-not $suffix) {
                $suffix = (Read-Host "Enter version suffix (e.g. Limited Edition, Import, Remaster, Japanese Edition)").Trim()
                if (-not $suffix) {
                    Write-Host "Suffix cannot be empty. Please enter a version name." -ForegroundColor Red
                }
            }
            # Sanitize the suffix the same way as album/artist names
            $safeSuffix = ConvertTo-SafeFolderName $suffix

            # Rebuild output directory with suffix appended to album name
            $safeAlbum = "$safeAlbum ($safeSuffix)"
            $finalOutputDir = Get-AlbumFolder -OutputDrive $outputDriveLetter -OutputFolder $OutputFolder -SafeArtist $safeArtist -SafeAlbum $safeAlbum -Audiobook:$Audiobook -Disc $script:SetDisc
            Write-Host "`nNew output directory:" -ForegroundColor Green
            Write-Host "  $finalOutputDir" -ForegroundColor White
            Write-Log "Version suffix applied: '$suffix' -> output dir: $finalOutputDir"
        }
    }
}

# ========== PATH LENGTH VALIDATION ==========
# Check worst-case output path against Windows MAX_PATH (260 chars) before starting
$MAX_PATH = 260
$worstCaseFilename = "01 - $(if ($artist) { $artist } else { 'Unknown Artist' }) - $album.$primaryFormat"
# Sanitize the same way the rename logic does
$worstCaseFilename = $worstCaseFilename -replace '[\\/:*?"<>|]', '_'
$worstCasePath = Join-Path $finalOutputDir $worstCaseFilename
$pathLength = $worstCasePath.Length
$WARNING_THRESHOLD = $MAX_PATH - 20

if ($pathLength -ge $MAX_PATH) {
    Write-Host "`n========================================" -ForegroundColor Red
    Write-Host "PATH TOO LONG" -ForegroundColor Red
    Write-Host "========================================" -ForegroundColor Red
    Write-Host "`nThe worst-case output path exceeds the Windows MAX_PATH limit ($MAX_PATH chars)." -ForegroundColor Red
    Write-Host "`n  Directory:  $finalOutputDir" -ForegroundColor White
    Write-Host "  Filename:   $worstCaseFilename" -ForegroundColor White
    Write-Host "  Total:      $pathLength chars (limit: $MAX_PATH)" -ForegroundColor Yellow
    Write-Host "`nSuggestions:" -ForegroundColor Cyan
    Write-Host "  - Use a shorter album name with -album" -ForegroundColor White
    Write-Host "  - Use a shorter artist name with -artist" -ForegroundColor White
    Write-Host "  - Change the output drive to one with a shorter base path" -ForegroundColor White
    Write-Host ""

    if ($script:IsProcessingQueue) {
        Write-Host "ProcessQueue mode: auto-continuing despite path length..." -ForegroundColor Yellow
    } else {
        $pathChoice = Read-Host "Continue anyway? (y/N)"
        if ($pathChoice -notmatch "^[Yy]") {
            Write-Host "Aborted by user." -ForegroundColor Yellow
            exit 0
        }
    }
    Write-Host "Continuing despite path length warning..." -ForegroundColor Yellow
} elseif ($pathLength -ge $WARNING_THRESHOLD) {
    Write-Host "`n--- PATH LENGTH WARNING ---" -ForegroundColor Yellow
    Write-Host "The output path is within 20 chars of the Windows MAX_PATH limit." -ForegroundColor Yellow
    Write-Host "  Directory:  $finalOutputDir" -ForegroundColor White
    Write-Host "  Filename:   $worstCaseFilename" -ForegroundColor White
    Write-Host "  Total:      $pathLength chars (limit: $MAX_PATH)" -ForegroundColor White
    Write-Host "  Remaining:  $($MAX_PATH - $pathLength) chars" -ForegroundColor White
    Write-Host ""
}

# ========== DRIVE CONFIRMATION ==========
# Show which drive will be used and confirm before proceeding
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "Ready to rip: $album" -ForegroundColor White
if ($script:ClaimedDrive) { Set-DriveClaim -DriveLetter $script:ClaimedDrive -Album $(if ($artist) { "$artist - $album" } else { $album }) }
if ($artist) {
    Write-Host "Artist: $artist" -ForegroundColor White
}
$bannerFormat = $format
if ($Quality -gt 0) { $bannerFormat += " @ ${Quality}kbps" }
Write-Host "Format: $bannerFormat" -ForegroundColor White
Write-Host "Using drive: $driveLetter" -ForegroundColor Yellow
Write-Host "Output drive: $outputDriveLetter" -ForegroundColor Yellow
Write-Host "Output path: $finalOutputDir" -ForegroundColor Yellow
if ($discMeta -and $discMeta.TrackCount) {
    # Surfaced here specifically so a disc query garbled by a mid-read USB disconnect
    # (which can make cyanrip see far fewer tracks than the disc actually has) is
    # visible before an unattended rip starts, not just discovered after the fact in
    # the finished output. A low count doesn't hard-block - some real EPs/singles are
    # genuinely short - it's flagged so a human who knows the album can catch it.
    $trackCountColor = if ($discMeta.TrackCount -le 2) { "Red" } else { "Yellow" }
    Write-Host "Tracks detected: $($discMeta.TrackCount)$(if ($discMeta.TrackCount -le 2) { ' -- unusually low; if this album has more tracks, the disc read may be incomplete (check the drive connection and retry before continuing)' })" -ForegroundColor $trackCountColor
}
if ($RequireMusicBrainz) {
    Write-Host "MusicBrainz: REQUIRED" -ForegroundColor Yellow
}
Write-Host "========================================" -ForegroundColor Cyan
if (-not $script:IsProcessingQueue) {
    $host.UI.RawUI.WindowTitle = "rip-audio - INPUT"
    # No Show-QuestionHint here: this is the last prompt before the rip, so
    # "a few more questions" would be untrue.
    Write-Host ""
    if ($discMeta -and $discMeta.TrackCount -and $discMeta.TrackCount -le 2) {
        # The red low-track-count warning above asks a human to check the drive before
        # continuing - auto-starting would defeat that, so wait for a real answer.
        $null = Read-Host "Press Enter to continue, or Ctrl+C to abort"
    } else {
        # Auto-start so a rip isn't left waiting at this prompt after all the details are in.
        $autoStartSeconds = 20
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $aborted = $false
        while ($sw.Elapsed.TotalSeconds -lt $autoStartSeconds) {
            $remaining = [math]::Ceiling($autoStartSeconds - $sw.Elapsed.TotalSeconds)
            Write-Host ("`rStarting in {0,2}s - Enter to start now, Esc to abort, Ctrl+C to quit " -f $remaining) -NoNewline -ForegroundColor White
            try {
                if ([Console]::KeyAvailable) {
                    $key = [Console]::ReadKey($true)
                    if ($key.Key -eq [ConsoleKey]::Escape) { $aborted = $true }
                    break
                }
            } catch [System.InvalidOperationException] {
                # Console input is redirected - KeyAvailable throws every time. Start now
                # rather than spinning out the countdown.
                break
            }
            Start-Sleep -Milliseconds 200
        }
        $sw.Stop()
        Write-Host ""
        if ($aborted) {
            Write-Host "Aborted - nothing was ripped." -ForegroundColor Yellow
            exit 0
        }
    }
}

# Disable close button to prevent accidental window closure during rip
Disable-ConsoleClose

# ========== SET WINDOW TITLE ==========
# Set PowerShell window title to help identify concurrent rips
if ($artist) {
    $windowTitle = "$artist - $album"
} else {
    $windowTitle = "$album"
}
$host.UI.RawUI.WindowTitle = $windowTitle

# ========== LOGGING SETUP ==========
$logDir = "C:\Music\logs"
if (!(Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logTimestamp = Get-Date -Format "yyyyMMdd_HHmmss"
# Sanitize album name for log file (remove invalid filename characters)
$logAlbumName = $album -replace '[\\/:*?"<>|]', '_'
if ($artist) {
    $logArtistName = $artist -replace '[\\/:*?"<>|]', '_'
    $script:LogFile = Join-Path $logDir "${logArtistName}_${logAlbumName}_${logTimestamp}.log"
} else {
    $script:LogFile = Join-Path $logDir "${logAlbumName}_${logTimestamp}.log"
}

Write-Timestamp "Session started"
Write-Log "========== RIP SESSION STARTED =========="
Write-Log "Album: $album"
if ($artist) {
    Write-Log "Artist: $artist"
}
Write-Log "Format: $bannerFormat"
Write-Log "Drive: $driveLetter"
Write-Log "Output Drive: $outputDriveLetter"
Write-Log "Final Output: $finalOutputDir"
Write-Log "RequireMusicBrainz: $RequireMusicBrainz"
Write-Log "Log file: $($script:LogFile)"

function Stop-WithError {
    param([string]$Step, [string]$Message)

    $host.UI.RawUI.WindowTitle = "$($host.UI.RawUI.WindowTitle) - ERROR"

    # Log the error
    Write-Log "========== ERROR =========="
    Write-Log "Failed at: $Step"
    Write-Log "Message: $Message"
    if ($script:CompletedSteps.Count -gt 0) {
        Write-Log "Completed steps: $(($script:CompletedSteps | ForEach-Object { "Step $($_.Number): $($_.Name)" }) -join ', ')"
    } else {
        Write-Log "Completed steps: (none)"
    }
    $remaining = Get-RemainingSteps
    if ($remaining.Count -gt 0) {
        Write-Log "Remaining steps: $(($remaining | ForEach-Object { "Step $($_.Number): $($_.Name)" }) -join ', ')"
    }
    Write-Log "Log file: $($script:LogFile)"

    # Use yellow for non-critical failures (rip succeeded, later step failed)
    $ripCompleted = $script:CompletedSteps | Where-Object { $_.Number -eq 1 }
    $bannerColor = if ($ripCompleted) { "Yellow" } else { "Red" }

    Write-Host "`n========================================" -ForegroundColor $bannerColor
    Write-Host "FAILED!" -ForegroundColor $bannerColor
    Write-Host "========================================" -ForegroundColor $bannerColor

    # Always show what was being processed
    Write-Host "`nProcessing: $(Get-AlbumSummary)" -ForegroundColor White

    Write-Host "`nError at: $Step" -ForegroundColor $bannerColor
    Write-Host "Message: $Message" -ForegroundColor $bannerColor

    # Show completed and remaining steps
    Show-StepsSummary -ShowRemaining

    # Show manual steps the user needs to handle
    Write-Host "`n--- MANUAL STEPS NEEDED ---" -ForegroundColor Cyan
    $remaining = Get-RemainingSteps
    foreach ($step in $remaining) {
        switch ($step.Number) {
            1 { Write-Host "  - Re-run cyanrip to rip the disc" -ForegroundColor Yellow }
            2 { Write-Host "  - Verify audio files were created" -ForegroundColor Yellow }
            3 { Write-Host "  - Open output directory to verify files" -ForegroundColor Yellow }
        }
    }

    # Open the relevant directory if it exists (skip in ProcessQueue mode)
    if (-not $script:IsProcessingQueue -and (Test-Path -LiteralPath $finalOutputDir)) {
        Write-Host "`n--- OPENING DIRECTORY ---" -ForegroundColor Cyan
        Write-Host "Opening: $finalOutputDir" -ForegroundColor Yellow
        Start-Process explorer.exe -ArgumentList "`"$($finalOutputDir.TrimEnd('\'))`""
    }

    Write-Host "`nLog file: $($script:LogFile)" -ForegroundColor Yellow
    Write-Host "`n========================================" -ForegroundColor $bannerColor
    Write-Host "Please complete the remaining steps manually" -ForegroundColor $bannerColor
    Write-Host "========================================`n" -ForegroundColor $bannerColor
    Enable-ConsoleClose

    if ($script:IsProcessingQueue) {
        throw "QUEUE_ITEM_FAILED"
    }
    exit 1
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "Audio CD Ripping Script (cyanrip)" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "Album: $album" -ForegroundColor White
if ($artist) {
    Write-Host "Artist: $artist" -ForegroundColor White
}
Write-Host "Format: $bannerFormat" -ForegroundColor White
Write-Host "Drive: $driveLetter" -ForegroundColor White
Write-Host "Output Drive: $outputDriveLetter" -ForegroundColor White
Write-Host "Final Output: $finalOutputDir" -ForegroundColor White
if ($ParanoiaLevel -ge 0) {
    Write-Host "Paranoia level: $ParanoiaLevel (cyanrip default: 3)" -ForegroundColor White
}
if ($Retries -ge 1) {
    Write-Host "Max retries: $Retries (cyanrip default: 10)" -ForegroundColor White
}
Write-Host "Log file: $($script:LogFile)" -ForegroundColor White
Write-Host "========================================`n" -ForegroundColor Cyan

# ========== STEP 1: RIP WITH CYANRIP ==========
Set-CurrentStep -StepNumber 1
Write-Log "STEP 1/4: Starting cyanrip..."
Write-Host "[STEP 1/4] Starting cyanrip..." -ForegroundColor Green
Write-Timestamp "Step 1 started"

# Check if destination drive is ready before attempting to create directories
Write-Host "Checking destination drive..." -ForegroundColor Yellow
$driveCheck = Test-DriveReady -Path $finalOutputDir
if (-not $driveCheck.Ready) {
    Stop-WithError -Step "STEP 1/4: Drive check" -Message $driveCheck.Message
}
Write-Host "Destination drive $($driveCheck.Drive) is ready" -ForegroundColor Green

# Create output directory if it doesn't exist
Write-Host "Creating directory: $finalOutputDir" -ForegroundColor Yellow
if (!(Test-Path -LiteralPath $finalOutputDir)) {
    New-Item -ItemType Directory -Path $finalOutputDir -Force | Out-Null
    Write-Host "Directory created successfully" -ForegroundColor Green
} else {
    # Check for existing files
    $existingFiles = Get-ChildItem -LiteralPath $finalOutputDir -File -ErrorAction SilentlyContinue
    if ($existingFiles -and $existingFiles.Count -gt 0) {
        Write-Host "`nWARNING: Directory already exists with $($existingFiles.Count) file(s):" -ForegroundColor Yellow
        Write-Host "  $finalOutputDir" -ForegroundColor White
        foreach ($ef in $existingFiles | Select-Object -First 5) {
            Write-Host "  - $($ef.Name)" -ForegroundColor Gray
        }
        if ($existingFiles.Count -gt 5) {
            Write-Host "  ... and $($existingFiles.Count - 5) more" -ForegroundColor Gray
        }

        # Check for existing audio files and attempt resume logic
        $formatExtMap = @{ "flac" = "*.flac"; "mp3" = "*.mp3"; "opus" = "*.opus"; "aac" = "*.m4a"; "wav" = "*.wav"; "alac" = "*.m4a" }
        $existingAudioFiles = @()
        $primaryExt = $formatExtMap[$primaryFormat]
        if ($primaryExt) {
            $existingAudioFiles = @(Get-ChildItem -LiteralPath $finalOutputDir -Filter $primaryExt -ErrorAction SilentlyContinue)
        }
        # If no files in primary format, check all audio formats
        if ($existingAudioFiles.Count -eq 0) {
            foreach ($fmt in $formatList) {
                $ext = $formatExtMap[$fmt]
                if ($ext) {
                    $existingAudioFiles = @(Get-ChildItem -LiteralPath $finalOutputDir -Filter $ext -ErrorAction SilentlyContinue)
                    if ($existingAudioFiles.Count -gt 0) { break }
                }
            }
        }

        $totalTrackCount = $null
        $script:ResumeTrackList = $null

        if ($existingAudioFiles.Count -gt 0) {
            # Always live-query rather than trust a .cue file for this decision - always
            # -Fresh, not conditional. A .cue file in the output folder can misreport the
            # disc's real track count: PR #145 already fixed one crash-recovery call site for
            # exactly this reason ("a cue file written during a rip that later crashed can
            # carry a track count corrupted by the same flaky connection that caused the
            # crash"), and a real incident confirmed this DEFAULT call site has the same
            # exposure - a crashed continue-rip-audio.ps1 attempt left a 1-track .cue behind
            # for a disc that actually has 16, and this resume-detection trusted it, declaring
            # "All 1 tracks already ripped and valid" and marking a 15-tracks-missing album
            # COMPLETE. A live disc query is cheap (a few seconds, no interactive prompt even
            # on a multi-release disc - see Get-DiscTrackCount's own -R 1 retry) and is the
            # only source of truth that can't be corrupted by an earlier failed attempt.
            $totalTrackCount = Get-DiscTrackCount -OutputDir $finalOutputDir -DriveLetter $driveLetter -Fresh
        }

        if ($totalTrackCount -and $existingAudioFiles.Count -gt 0) {
            # Parse track numbers from existing filenames and validate integrity
            $validTracks = @()
            $invalidTracks = @()
            foreach ($af in $existingAudioFiles) {
                $trackNum = $null
                # Handle both "01 - Title.flac" and "1.01 - Title.flac" (multi-disc) formats
                # (and an audiobook's "Book - Disc 1 - 01 - Title")
                $nameParts = Get-TrackNameParts -BaseName $af.BaseName -Book $(if ($Audiobook) { $safeAlbum })
                if ($nameParts) {
                    $trackNum = $nameParts.Track
                }

                if ($trackNum) {
                    if (Test-TrackIntegrity -FilePath $af.FullName) {
                        $validTracks += $trackNum
                    } else {
                        $invalidTracks += $trackNum
                        # An empty one (cyanrip now and then leaves the last MP3 empty, and calls it
                        # ripped) would stay beside the new file, which can get another name
                        if ($af.Length -eq 0) { Remove-Item -LiteralPath $af.FullName -Force -ErrorAction SilentlyContinue }
                    }
                }
            }

            $validTracks = $validTracks | Sort-Object -Unique
            $allDiscTracks = 1..$totalTrackCount
            $missingTracks = @($allDiscTracks | Where-Object { $_ -notin $validTracks })

            if ($missingTracks.Count -eq 0) {
                # All tracks already ripped and valid
                Write-Host "`nAll $totalTrackCount tracks already ripped and valid." -ForegroundColor Green
                if ($invalidTracks.Count -gt 0) {
                    Write-Host "  ($($invalidTracks.Count) invalid file(s) will be overwritten)" -ForegroundColor Yellow
                }

                if ($script:IsProcessingQueue) {
                    Write-Host "ProcessQueue mode: all tracks valid, skipping rip." -ForegroundColor Yellow
                    Write-Log "All $totalTrackCount tracks already valid - skipping rip (ProcessQueue)"
                    # Skip straight to step 2 (verify) by jumping past the rip
                    $script:ResumeTrackList = $null
                    $script:SkipRip = $true
                } else {
                    Show-QuestionHint
                    Write-Host "Skip rip? (all tracks present)" -ForegroundColor Cyan
                    Write-Host "  [1] Skip (keep existing files)" -ForegroundColor Yellow
                    Write-Host "  [2] Re-rip all tracks from scratch" -ForegroundColor Yellow
                    Write-Host "  [3] Abort" -ForegroundColor Yellow

                    $choice = Read-ExistingFolderChoice -Count 3 -Folder $finalOutputDir

                    if ($choice -eq '1') {
                        Write-Host "Skipping rip - using existing files." -ForegroundColor Green
                        Write-Log "All $totalTrackCount tracks valid - user chose to skip rip"
                        $script:SkipRip = $true
                    } elseif ($choice -eq '3') {
                        Stop-Aborted "the files of this disc are already there, and nothing is ever overwritten: $finalOutputDir"
                    } else {
                        Write-Host "Re-ripping all tracks from scratch." -ForegroundColor Yellow
                        Write-Log "User chose to re-rip all tracks"
                    }
                }
            } elseif ($validTracks.Count -eq 0) {
                # No valid tracks -- fall back to simple menu (nothing to resume from)
                Write-Host "`nNo valid tracks found (0/$totalTrackCount)." -ForegroundColor Yellow
                if ($invalidTracks.Count -gt 0) {
                    Write-Host "  $($invalidTracks.Count) file(s) found but failed integrity check." -ForegroundColor Yellow
                }

                if ($script:IsProcessingQueue) {
                    Write-Host "ProcessQueue mode: auto-continuing (full rip)..." -ForegroundColor Yellow
                } else {
                    Show-QuestionHint
                    Write-Host "Choose an option:" -ForegroundColor Cyan
                    Write-Host "  [1] Continue (rip all tracks)" -ForegroundColor Yellow
                    Write-Host "  [2] Abort" -ForegroundColor Yellow

                    $choice = Read-ExistingFolderChoice -Count 2 -Folder $finalOutputDir

                    if ($choice -eq '2') {
                        Stop-Aborted "the files of this disc are already there, and nothing is ever overwritten: $finalOutputDir"
                    }
                }
                # Remove the stale/invalid audio files so cyanrip can rip fresh.
                # cyanrip will not overwrite existing files, so leaving them
                # behind produces a silent failure with 0-byte outputs.
                $staleAudio = Get-ChildItem -LiteralPath $finalOutputDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav",".aac") }
                if ($staleAudio -and $staleAudio.Count -gt 0) {
                    Write-Host "Removing $($staleAudio.Count) stale audio file(s) before fresh rip..." -ForegroundColor Yellow
                    foreach ($stale in $staleAudio) {
                        try {
                            Remove-Item -LiteralPath $stale.FullName -Force -ErrorAction Stop
                        } catch {
                            Write-Host "  Failed to remove $($stale.Name): $_" -ForegroundColor Red
                        }
                    }
                    Write-Log "Removed $($staleAudio.Count) stale audio file(s) before fresh rip"
                }
                Write-Log "No valid tracks found - continuing with full rip"
            } else {
                # Partial rip -- offer resume
                $validList = ($validTracks | ForEach-Object { $_.ToString() }) -join ", "
                $missingList = ($missingTracks | ForEach-Object { $_.ToString() }) -join ", "
                Write-Host "`nValid: $($validTracks.Count)/$totalTrackCount tracks ($validList)" -ForegroundColor Green
                Write-Host "Missing: $($missingTracks.Count) tracks ($missingList)" -ForegroundColor Yellow
                if ($invalidTracks.Count -gt 0) {
                    $invalidList = ($invalidTracks | ForEach-Object { $_.ToString() }) -join ", "
                    Write-Host "Invalid (will re-rip): $($invalidTracks.Count) tracks ($invalidList)" -ForegroundColor Yellow
                    # Add invalid tracks to missing list for re-rip
                    $missingTracks = @($missingTracks + $invalidTracks | Sort-Object -Unique)
                    $missingList = ($missingTracks | ForEach-Object { $_.ToString() }) -join ", "
                }

                if ($script:IsProcessingQueue -or $Unattended) {
                    # Auto-resume in ProcessQueue mode, and with nobody there to ask: only the
                    # missing tracks are ripped, so nothing good is overwritten
                    Write-Host "No questions mode: auto-resuming (ripping tracks $missingList)..." -ForegroundColor Yellow
                    $script:ResumeTrackList = ($missingTracks | ForEach-Object { $_.ToString() }) -join ","
                    Write-Log "Auto-resuming: ripping tracks $missingList ($($missingTracks.Count) of $totalTrackCount)"
                } else {
                    Show-QuestionHint
                    Write-Host "Choose an option:" -ForegroundColor Cyan
                    Write-Host "  [1] Resume (rip tracks $missingList only)" -ForegroundColor Yellow
                    Write-Host "  [2] Re-rip all tracks from scratch" -ForegroundColor Yellow
                    Write-Host "  [3] Abort" -ForegroundColor Yellow

                    $choice = Read-ExistingFolderChoice -Count 3 -Folder $finalOutputDir

                    if ($choice -eq '1') {
                        $script:ResumeTrackList = ($missingTracks | ForEach-Object { $_.ToString() }) -join ","
                        Write-Host "Resuming: will rip tracks $missingList only." -ForegroundColor Green
                        Write-Log "Resuming: ripping tracks $missingList ($($missingTracks.Count) of $totalTrackCount)"
                    } elseif ($choice -eq '3') {
                        Stop-Aborted "the files of this disc are already there, and nothing is ever overwritten: $finalOutputDir"
                    } else {
                        Write-Host "Re-ripping all tracks from scratch." -ForegroundColor Yellow
                        Write-Log "User chose to re-rip all tracks"
                    }
                }
            }
        } else {
            # Could not determine track count -- fall back to original 2-option menu
            if ($script:IsProcessingQueue) {
                Write-Host "ProcessQueue mode: auto-continuing with existing directory..." -ForegroundColor Yellow
            } else {
                Show-QuestionHint
                Write-Host "Choose an option:" -ForegroundColor Cyan
                Write-Host "  [1] Continue (deletes the audio files already there, then rips the whole disc)" -ForegroundColor Yellow
                Write-Host "  [2] Abort" -ForegroundColor Yellow

                $choice = Read-ExistingFolderChoice -Count 2 -Folder $finalOutputDir

                if ($choice -eq '2') {
                    Stop-Aborted "the files of this disc are already there, and nothing is ever overwritten: $finalOutputDir"
                }
            }
            Write-Log "User chose to continue with existing directory"

            # Clean up existing audio files before the full blind re-rip this branch is
            # about to run (no track count means no way to build a targeted -l resume
            # list, so every track gets ripped fresh). Without this, cyanrip - which
            # never overwrites an existing filename - just writes its freshly-ripped
            # tracks under DIFFERENT names alongside whatever was already there, and the
            # "may overwrite existing files" wording above turns out not to be true. Real
            # incident: a stale, mistagged leftover file from an earlier crashed attempt
            # collided with the post-rip rename step for the genuinely fresh track 1,
            # leaving both a bogus 0.15MB file AND an unrenamed real one side by side.
            $staleAudio = Get-ChildItem -LiteralPath $finalOutputDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav",".aac") }
            if ($staleAudio -and $staleAudio.Count -gt 0) {
                Write-Host "Removing $($staleAudio.Count) existing audio file(s) before fresh rip..." -ForegroundColor Yellow
                foreach ($stale in $staleAudio) {
                    try {
                        Remove-Item -LiteralPath $stale.FullName -Force -ErrorAction Stop
                    } catch {
                        Write-Host "  Failed to remove $($stale.Name): $_" -ForegroundColor Red
                    }
                }
                Write-Log "Removed $($staleAudio.Count) existing audio file(s) before fresh rip (track count unknown)"
            }
        }
    } else {
        Write-Host "Directory already exists (empty)" -ForegroundColor Gray
    }
}

# Build cyanrip command
# cyanrip options:
#   -D <dir>  : Output directory
#   -o <fmt>  : Output format (flac, mp3, opus, etc.)
#   -d <dev>  : CD drive device (e.g., D:)
#   MusicBrainz lookup is automatic

if ($script:SkipRip) {
    Write-Host "`nSkipping rip - all tracks already present." -ForegroundColor Green
    Write-Timestamp "Step 1 skipped (all tracks present)"
    Write-Log "STEP 1/4: Skipped (all tracks already valid)"
    Complete-CurrentStep
} else {
# Test MusicBrainz API connectivity before starting
# Note: The API (musicbrainz.org/ws/2/) is different from the website and requires User-Agent
Write-Host "`nChecking MusicBrainz API connectivity..." -ForegroundColor Yellow
$skipMusicBrainz = $false
try {
    # The health check is a small request and can pass while MusicBrainz is still refusing
    # the full disc lookup cyanrip makes (2026-11-22: "MusicBrainz API: OK", then cyanrip
    # 503). If discovery just saw that happen, say so now rather than after cyanrip fails.
    if ($script:MbFullLookupFailed) { throw "MusicBrainz refused the track-name lookup a moment ago, and cyanrip makes the same request" }
    # Lightweight lookup, retried with backoff on 503 (see Invoke-MusicBrainzHealthCheck)
    Invoke-MusicBrainzHealthCheck
    Write-Host "MusicBrainz API: OK" -ForegroundColor Green
} catch {
    Write-Host "MusicBrainz API: UNREACHABLE" -ForegroundColor Red
    Write-Host "  (API may be down, rate-limited, or blocked)" -ForegroundColor Gray
    Write-Host "  Reason: $($_.Exception.Message)" -ForegroundColor DarkGray
    Write-Log "MusicBrainz connectivity check failed: $($_.Exception.Message)"

    # In ProcessQueue mode, auto-continue without metadata (unless RequireMusicBrainz is set)
    if ($script:IsProcessingQueue -and -not $RequireMusicBrainz) {
        Write-Host "ProcessQueue mode: auto-continuing without MusicBrainz metadata" -ForegroundColor Yellow
        Write-Log "MusicBrainz API unreachable - ProcessQueue auto-continuing without metadata"
        $skipMusicBrainz = $true
        $script:MetadataSource = "Generic"
    } elseif ($RequireMusicBrainz) {
        Write-Host "`n  -RequireMusicBrainz is set, cannot continue without MusicBrainz." -ForegroundColor Red
        Write-Host "  [R] Retry connection" -ForegroundColor White
        Write-Host "  [Q] Quit" -ForegroundColor White
        Write-Host ""

        $resolved = $false
        $mbRetryCount = 0
        while (-not $resolved) {
            $mbChoice = Read-Host "Choice (R/q)"
            if ($mbChoice -eq "" -or $mbChoice -match "^[Rr]") {
                $mbRetryCount++
                # A 503 from a shared public service often needs a moment, not an instant
                # re-hit - hitting Enter/R repeatedly with no gap just resends the same
                # request into the same rate limit/outage window. Backs off a little more
                # on each successive retry (capped at 15s) rather than a flat delay, so a
                # brief blip clears fast but a real outage doesn't get hammered.
                $mbBackoffSeconds = [Math]::Min(5 * $mbRetryCount, 15)
                Write-Host "Waiting ${mbBackoffSeconds}s before retrying (attempt $mbRetryCount) - avoids hammering a possibly rate-limited or still-recovering API..." -ForegroundColor DarkGray
                Start-Sleep -Seconds $mbBackoffSeconds
                Write-Host "Retrying..." -ForegroundColor Yellow
                try {
                    Invoke-MusicBrainzHealthCheck
                    Write-Host "MusicBrainz API: OK" -ForegroundColor Green
                    $resolved = $true
                } catch {
                    Write-Host "MusicBrainz API: Still unreachable" -ForegroundColor Red
                    Write-Host "  Reason: $($_.Exception.Message)" -ForegroundColor DarkGray
                    Write-Log "MusicBrainz connectivity retry $mbRetryCount failed: $($_.Exception.Message)"
                    Write-Host "  [R] Retry | [Q] Quit" -ForegroundColor White
                }
            } elseif ($mbChoice -match "^[Qq]") {
                Stop-Aborted "MusicBrainz could not be reached."
            } else {
                Write-Host "Invalid choice. Enter R or Q" -ForegroundColor Yellow
            }
        }
    } else {
        Show-MusicBrainzBusyHelp

        $resolved = $false
        $mbRetryCount = 0
        while (-not $resolved) {
            $mbChoice = Read-ChoiceWithTimeout -Prompt "Choice (C/r/q)" -Keys "C","R","Q" -Default "C"
            if ($mbChoice -match "^[Rr]") {
                $mbRetryCount++
                # Same reasoning as the -RequireMusicBrainz retry loop above: back off a
                # little more on each successive retry (capped at 15s) instead of an
                # instant re-hit, so a brief blip clears fast without hammering a real
                # outage or rate limit.
                $mbBackoffSeconds = [Math]::Min(5 * $mbRetryCount, 15)
                Write-Host "Waiting ${mbBackoffSeconds}s before retrying (attempt $mbRetryCount) - avoids hammering a possibly rate-limited or still-recovering API..." -ForegroundColor DarkGray
                Start-Sleep -Seconds $mbBackoffSeconds
                Write-Host "Retrying..." -ForegroundColor Yellow
                try {
                    Invoke-MusicBrainzHealthCheck
                    Write-Host "MusicBrainz API: OK" -ForegroundColor Green
                    $resolved = $true
                } catch {
                    Write-Host "MusicBrainz API: Still unreachable" -ForegroundColor Red
                    Write-Host "  Reason: $($_.Exception.Message)" -ForegroundColor DarkGray
                    Write-Log "MusicBrainz connectivity retry $mbRetryCount failed: $($_.Exception.Message)"
                    Write-Host "  [C] Continue - rip now, fix names afterwards (Enter / 30s) | [R] Retry | [Q] Quit" -ForegroundColor White
                }
            } elseif ($mbChoice -eq "" -or $mbChoice -match "^[Cc]") {
                Write-Host "Will continue without MusicBrainz metadata" -ForegroundColor Yellow
                Write-Log "MusicBrainz API unreachable - user chose to continue without metadata"
                $skipMusicBrainz = $true
                $script:MetadataSource = "Generic"
                $resolved = $true
            } elseif ($mbChoice -match "^[Qq]") {
                Stop-Aborted "MusicBrainz could not be reached."
            } else {
                Write-Host "Invalid choice. Enter R, C, or Q" -ForegroundColor Yellow
            }
        }
    }
}

# Save disc ID to .discid file for future metadata lookups. A resume run while
# MusicBrainz is down has no release ID of its own, so keep the one an earlier run in
# this folder recorded - it's what lets the titles be recovered after the rip.
$discIdFile = Join-Path $finalOutputDir ".discid"
$script:KnownDiscId = if ($discMeta) { $discMeta.DiscId } else { $null }
$script:KnownReleaseId = if ($discMeta) { $discMeta.ReleaseId } else { $null }
$givenDisc = if ($script:IsProcessingQueue) { $null } else { Read-DiscInfo -Path $DiscInfo }
if ($givenDisc -and (-not $script:KnownDiscId -or $script:KnownDiscId -eq $givenDisc.DiscId)) {
    $script:KnownDiscId = $givenDisc.DiscId
    if (-not $script:KnownReleaseId) { $script:KnownReleaseId = $givenDisc.ReleaseId }
    if (-not $script:DiscoveryTitles) { $script:DiscoveryTitles = $givenDisc.Titles }
}
if (Test-Path -LiteralPath $discIdFile) {
    $savedIds = Get-Content -LiteralPath $discIdFile -ErrorAction SilentlyContinue
    $savedDiscId = ($savedIds | Where-Object { $_ -match '^DISCID=(.+)$' } | ForEach-Object { $Matches[1] } | Select-Object -First 1)
    $savedReleaseId = ($savedIds | Where-Object { $_ -match '^RELEASEID=(.+)$' } | ForEach-Object { $Matches[1] } | Select-Object -First 1)
    if (-not $script:KnownDiscId) { $script:KnownDiscId = $savedDiscId }
    if (-not $script:KnownReleaseId -and $savedDiscId -eq $script:KnownDiscId) { $script:KnownReleaseId = $savedReleaseId }
}
if ($script:KnownDiscId) {
    $discIdContent = @(
        "# MusicBrainz Disc ID - do not edit"
        "# Created by rip-audio.ps1 on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        "DISCID=$($script:KnownDiscId)"
    )
    if ($script:KnownReleaseId) {
        $discIdContent += "RELEASEID=$($script:KnownReleaseId)"
    }
    $discIdContent | Set-Content -LiteralPath $discIdFile -Encoding UTF8
    Write-Host "Saved disc ID: $($script:KnownDiscId)" -ForegroundColor Gray
    Write-Log "Saved .discid file: $($script:KnownDiscId)"
}

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  It's ripping time! No more inputs needed." -ForegroundColor Cyan
Write-Host "  Make a coffee and come back later." -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "Executing cyanrip command..." -ForegroundColor Yellow

# cyanrip's -D option is a naming scheme, not an absolute path
# We need to: 1) cd to parent directory, 2) use album folder name for -D
$parentDir = Split-Path -Parent $finalOutputDir
$albumFolder = Split-Path -Leaf $finalOutputDir

# Build the cyanrip arguments
# Let cyanrip query MusicBrainz for metadata (track names, album art, etc.)
$cyanripArgs = @(
    "-D", $albumFolder,
    "-o", $format,
    "-d", $driveLetter,
    "-s", "0"
)

# Add paranoia level flag (cyanrip default is 3; lower values skip bad sectors faster)
if ($ParanoiaLevel -ge 0) {
    $cyanripArgs += @("-P", "$ParanoiaLevel")
}

# Add retries flag (cyanrip default is 10; lower values give up on unreadable frames sooner)
if ($Retries -ge 1) {
    $cyanripArgs += @("-r", "$Retries")
}

# Add bitrate flag for lossy formats
$hasLossy = ($formatList | Where-Object { $_ -in $lossyFormats }).Count -gt 0
if ($Quality -gt 0 -and $hasLossy) {
    $cyanripArgs += @("-b", "$Quality")
}

# Picked by track lengths: MusicBrainz does not know this disc ID, so cyanrip's own lookup
# would only fail. Rip with -N; the saved titles name the files afterwards.
if ($script:TrackLengthMatch -and -not $skipMusicBrainz) {
    $skipMusicBrainz = $true
    Write-Log "Ripping with -N: album picked by track lengths (disc ID not in MusicBrainz)"
}

# Add -N flag if user chose to skip MusicBrainz
if ($skipMusicBrainz) {
    $cyanripArgs += @("-N")
}

# An audiobook's tags: the title and author given, the same on every disc, so players keep
# the set together. cyanrip still takes the track names from MusicBrainz.
if ($Audiobook) {
    $bookTags = "album=$(ConvertTo-CyanripValue $album)"
    if ($artist) { $bookTags += ":album_artist=$(ConvertTo-CyanripValue $artist)" }
    $cyanripArgs += @("-a", "$($bookTags):genre=Audiobook")
    if ($script:SetDisc -gt 0 -and $TotalDiscs -ge $script:SetDisc) { $cyanripArgs += @("-c", "$($script:SetDisc)/$TotalDiscs") }
}

# Add -R flag if release was pre-selected during discovery
if ($script:ReleaseChoice) {
    $cyanripArgs += @("-R", $script:ReleaseChoice)
}

# Add -l flag for resume mode (rip only missing tracks)
if ($script:ResumeTrackList) {
    $cyanripArgs += @("-l", $script:ResumeTrackList)
}

$paranoiaFlag = if ($ParanoiaLevel -ge 0) { " -P $ParanoiaLevel" } else { "" }
$retriesFlag = if ($Retries -ge 1) { " -r $Retries" } else { "" }
$qualityFlag = if ($Quality -gt 0 -and $hasLossy) { " -b $Quality" } else { "" }
$releaseFlag = if ($script:ReleaseChoice) { " -R $($script:ReleaseChoice)" } else { "" }
$resumeFlag = if ($script:ResumeTrackList) { " -l $($script:ResumeTrackList)" } else { "" }
$cmdDisplay = "cyanrip -D `"$albumFolder`" -o $format -d $driveLetter -s 0$paranoiaFlag$retriesFlag$qualityFlag$(if ($skipMusicBrainz) { ' -N' })$releaseFlag$resumeFlag"
Write-Host "Working directory: $parentDir" -ForegroundColor Gray
Write-Host "Command: $cmdDisplay" -ForegroundColor Gray
Write-Log "cyanrip working directory: $parentDir"
Write-Log "cyanrip command: $cmdDisplay"

# Execute cyanrip from the parent directory with cdio error detection.
# If cyanrip hits repeated cdio errors (unreadable sectors), kill it and
# auto-resume skipping the failed track rather than freezing indefinitely.
$cdioErrorThreshold = 30  # consecutive cdio error lines before killing
# Separate watchdog for the case the cdio-error counter can't catch: cyanrip going
# completely silent (no progress lines, no errors, nothing) while working - or stuck -
# deep in a paranoia-level retry loop below the 10% progress-display threshold on a
# damaged/dirty sector. Confirmed live: the same disc twice produced a fully silent,
# apparently-hung terminal with no error text at all to trigger the counter above.
$silenceTimeoutMinutes = 5  # minutes with zero output before treating cyanrip as stuck
if ($env:RIPAUDIO_STALL_MINUTES) { $silenceTimeoutMinutes = [double]$env:RIPAUDIO_STALL_MINUTES }   # for tests
# Until the header's "Tracks:" line or a track's progress appears, $setupTimeoutMinutes (set
# near the top) applies instead, and a kill or crash in that phase never skips a track (see
# Get-CyanripResumeDecision).
$script:StuckReason = $null   # why ripping was given up, for the message at the end
$script:SkippedTracks = @()

# The first track this cyanrip run will rip after -LastCompleted: from its -l list
# (resume runs) or, without one, the next track number.
function Get-NextTrackToRip {
    param([string[]]$CyanripArgs = @(), [int]$LastCompleted = 0)
    $i = [array]::IndexOf($CyanripArgs, '-l')
    if ($i -ge 0 -and $i + 1 -lt $CyanripArgs.Count) {
        $next = @("$($CyanripArgs[$i + 1])" -split ',' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ } | Where-Object { $_ -gt $LastCompleted } | Sort-Object)
        if ($next.Count -gt 0) { return $next[0] }
    }
    return $LastCompleted + 1
}

# What to do after a cyanrip run was killed or crashed. -Requested: the tracks that run
# was asked for. A run that never started ripping (still setting the disc up) is retried
# with the same tracks while -SetupRetriesLeft lasts, then stopped - never a skip, as no
# track was read. Otherwise the first unfinished track is skipped and the rest resumed.
# Returns Action (retry / skip / stop / done), FailedTrack and Remaining.
function Get-CyanripResumeDecision {
    param([int[]]$Requested = @(), [int]$LastCompleted = 0, [bool]$RipStarted = $true, [int]$SetupRetriesLeft = 0, [bool]$DiscOut = $false, [int]$SilentTracks = 0)
    $pending = @($Requested | Where-Object { $_ -gt $LastCompleted })
    if ($pending.Count -eq 0) { return [pscustomobject]@{ Action = 'done'; FailedTrack = 0; Remaining = @() } }
    # The disc is gone, or it hangs on one track after another: more tries only cost time
    if ($DiscOut -or $SilentTracks -ge 2) { return [pscustomobject]@{ Action = 'stop'; FailedTrack = 0; Remaining = $pending } }
    if (-not $RipStarted) {
        $action = if ($SetupRetriesLeft -gt 0) { 'retry' } else { 'stop' }
        return [pscustomobject]@{ Action = $action; FailedTrack = 0; Remaining = $pending }
    }
    $rest = @($pending | Select-Object -Skip 1)
    return [pscustomobject]@{ Action = 'skip'; FailedTrack = $pending[0]; Remaining = $rest }
}

# A native crash (Windows structured-exception exit codes, e.g. -1073741819 /
# 0xC0000005 access violation) always shows up as a huge negative Int32 -- normal
# cyanrip exits are small (0, 1, a handful of others). Distinguished from the
# cdio-error watchdog kill above: that's cyanrip *reporting* trouble on a track
# and being killed deliberately; this is cyanrip itself dying unexpectedly,
# typically from the same flaky USB/drive connection dropping mid-read. Both
# cases warrant the same auto-resume treatment below.
function Test-CyanripCrashExit {
    param([long]$ExitCode)
    return $ExitCode -le -1000000
}

# True when Windows said a disc left this drive AND the drive now says it is empty. Only asked
# after such a message and once cyanrip has gone quiet, so a working rip is never disturbed.
function Test-DiscTakenOut {
    param([string]$DriveLetter, [scriptblock]$Probe = { param($d) [System.IO.DriveInfo]::new($d).IsReady })
    if (-not (Get-Event -SourceIdentifier 'ripaudio-disc-out' -ErrorAction SilentlyContinue)) { return $false }
    Remove-Event -SourceIdentifier 'ripaudio-disc-out' -ErrorAction SilentlyContinue
    $shell = [powershell]::Create()
    [void]$shell.AddScript($Probe.ToString()).AddArgument($DriveLetter)
    $asked = $shell.BeginInvoke()
    # No answer: the drive hangs, which the silence limits deal with
    if (-not $asked.AsyncWaitHandle.WaitOne(5000)) { return $false }
    try { return (@($shell.EndInvoke($asked))[0] -eq $false) } catch { return $false } finally { $shell.Dispose() }
}

function Start-CyanripWithErrorDetection {
    param(
        [string[]]$CyanripArgs,
        [string]$WorkDir
    )

    $cyanripPath = (Get-Command cyanrip -ErrorAction Stop).Source
    $psi = [System.Diagnostics.ProcessStartInfo]::new($cyanripPath)
    # ProcessStartInfo.ArgumentList is a .NET Core / .NET 5+ API and is NULL
    # on PowerShell 5.1 (.NET Framework 4.x). Calling .Add() on the null
    # collection silently fails inside a try/catch and the process launches
    # with zero arguments -- cyanrip then exits 0 without doing anything.
    # Build a quoted argument string and set $psi.Arguments instead (works
    # on both .NET Framework and .NET Core).
    #
    # The parameter is deliberately NOT named $Args -- $Args is a reserved
    # PowerShell automatic variable, and a function parameter with that name
    # is silently overridden by the (empty) automatic $args, so the caller's
    # argument array never reaches the body of the function.
    $quotedArgs = @()
    foreach ($a in $CyanripArgs) {
        if ([string]::IsNullOrEmpty($a)) {
            $quotedArgs += '""'
        } elseif ($a -match '[\s"]') {
            $quotedArgs += '"' + ($a -replace '"', '\"') + '"'
        } else {
            $quotedArgs += $a
        }
    }
    $psi.Arguments = $quotedArgs -join ' '
    $psi.WorkingDirectory = $WorkDir
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi

    # Use Task-based async reads instead of OutputDataReceived events.
    # In PowerShell 5.1 the scriptblock registered via .add_OutputDataReceived
    # runs in a different scope and cannot see the local ConcurrentQueue, so
    # lines are silently dropped and the rip appears to hang with no console
    # output. StreamReader.ReadLineAsync() returns a Task we can poll directly
    # on the main thread, which sidesteps the scope problem.
    [void]$proc.Start()

    $outputLines = [System.Collections.ArrayList]::new()
    $consecutiveCdioErrors = 0
    $lastCompletedTrack = 0
    $killedDueToErrors = $false
    $killedForSilence = $false
    $discOut = $false
    $noticesShown = 0
    # Windows says when a disc leaves the drive; asking the drive itself could disturb the rip
    $watching = $false
    try {
        Unregister-Event -SourceIdentifier 'ripaudio-disc-out' -ErrorAction SilentlyContinue
        Remove-Event -SourceIdentifier 'ripaudio-disc-out' -ErrorAction SilentlyContinue
        Register-CimIndicationEvent -Query "SELECT * FROM Win32_VolumeChangeEvent WHERE EventType = 3 AND DriveName = '$("$driveLetter".Substring(0, 1)):'" -SourceIdentifier 'ripaudio-disc-out' -ErrorAction Stop | Out-Null
        $watching = $true
    } catch { Write-Log "Cannot be told when the disc is taken out: $_" }
    # False until cyanrip's header ("Tracks:") or a track's progress shows it has finished
    # setting the disc up; until then $setupTimeoutMinutes applies instead.
    $ripStarted = $false
    # Reset every time ANY output line is read (progress, error, anything) - tracks
    # wall-clock time since cyanrip last said something, independent of the cdio-error
    # counter above, which only advances on lines matching specific error text and
    # never fires if cyanrip goes fully silent instead of erroring.
    $lastActivityTime = Get-Date

    $stdoutTask = $proc.StandardOutput.ReadLineAsync()
    $stderrTask = $proc.StandardError.ReadLineAsync()
    $stdoutEof = $false
    $stderrEof = $false

    # Progress milestone tracking: cyanrip emits a progress line per sector
    # (hundreds per second). Only surface the first time each track crosses
    # a 10% boundary so the console stays informative without being spammy.
    $progressTrack = -1
    $progressBucket = -1
    $ripProgress = New-RipProgress -Title "$album ($driveLetter)" -CyanripArgs $CyanripArgs

    # Ctrl+C (or any error) ends this function through the finally below, which kills
    # cyanrip: left running it kept the drive busy with nothing watching it (2026-12-06).
    try {
    while (-not ($proc.HasExited -and $stdoutEof -and $stderrEof)) {
        $anyRead = $false

        foreach ($taskRef in @('stdout', 'stderr')) {
            if ($taskRef -eq 'stdout') {
                if ($stdoutEof) { continue }
                $task = $stdoutTask
                $reader = $proc.StandardOutput
            } else {
                if ($stderrEof) { continue }
                $task = $stderrTask
                $reader = $proc.StandardError
            }

            if (-not $task.IsCompleted) { continue }

            $line = $task.Result
            if ($null -eq $line) {
                if ($taskRef -eq 'stdout') { $stdoutEof = $true } else { $stderrEof = $true }
                continue
            }

            $anyRead = $true
            $lastActivityTime = Get-Date
            $noticesShown = 0
            $script:DriveStuck = $false
            if (-not $ripStarted -and ($line -match '^\s*Tracks:\s*$' -or $line -match 'track\s+\d+.*progress' -or $line -match 'Track\s+\d+\s+ripped')) { $ripStarted = $true }
            [void]$outputLines.Add($line)
            Update-RipProgress -Progress $ripProgress -Line $line

            # Collapse cyanrip's per-sector progress ticker down to one line
            # per 10% milestone per track. Suppress the 0-9% bucket -- at
            # ~0.01% cyanrip has no sample history so its ETA is nonsense
            # (e.g. "424h 29m"). First milestone shown is 10%.
            $suppress = $false
            if ($line -match 'track\s+(\d+).*progress\s*-\s*(\d+)\.\d+%') {
                $trackNum = [int]$Matches[1]
                $pct = [int]$Matches[2]
                $bucket = [Math]::Floor($pct / 10) * 10
                if ($trackNum -ne $progressTrack) {
                    $progressTrack = $trackNum
                    $progressBucket = -1
                }
                if ($bucket -lt 10 -or $bucket -le $progressBucket) {
                    $suppress = $true
                } else {
                    $progressBucket = $bucket
                }
            }
            if (-not $suppress) {
                Show-RipProgress -Progress $ripProgress -Hide
                Write-Host $line
            }

            if ($line -match 'Track\s+(\d+)\s+ripped and encoded successfully') {
                $lastCompletedTrack = [int]$Matches[1]
                $consecutiveCdioErrors = 0
            }

            if ($line -match 'cdio error|Unknown, unrecoverable error reading data') {
                $consecutiveCdioErrors++
            } elseif ($line -match '\S' -and $line -notmatch 'cdio error|Unknown, unrecoverable error') {
                $consecutiveCdioErrors = 0
            }

            if ($consecutiveCdioErrors -ge $cdioErrorThreshold) {
                $failedTrack = $lastCompletedTrack + 1
                Show-RipProgress -Progress $ripProgress -Hide
                Write-Host "`n*** CDIO ERROR: Track $failedTrack is unreadable -- skipping ***" -ForegroundColor Red
                Write-Log "Track ${failedTrack}: unreadable (cdio error threshold exceeded) -- killing cyanrip"
                $killedDueToErrors = $true
                try { $proc.Kill() } catch {}
                break
            }

            # Start the next read on this stream
            $nextTask = $reader.ReadLineAsync()
            if ($taskRef -eq 'stdout') { $stdoutTask = $nextTask } else { $stderrTask = $nextTask }
        }

        if ($killedDueToErrors) { break }

        # Redrawn once a second even when cyanrip is silent, and as soon as a burst of lines ends
        if (-not $anyRead -or ((Get-Date) - $ripProgress.LastDrawn).TotalSeconds -ge 1) { Show-RipProgress -Progress $ripProgress }

        if (-not $anyRead) {
            $limit = if ($ripStarted) { $silenceTimeoutMinutes } else { $setupTimeoutMinutes }
            $silent = (Get-Date) - $lastActivityTime
            if (-not $proc.HasExited -and $silent.TotalSeconds -ge 5 -and (Test-DiscTakenOut -DriveLetter $driveLetter)) {
                Show-RipProgress -Progress $ripProgress -Hide
                Write-Host "`n*** The disc was taken out of $driveLetter - stopping ***" -ForegroundColor Red
                Write-Log "The disc was taken out of $driveLetter -- killing cyanrip"
                $killedDueToErrors = $true
                $discOut = $true
                try { $proc.Kill() } catch {}
                break
            }
            if (-not $proc.HasExited -and $silent.TotalMinutes -lt $limit) {
                $before = $noticesShown
                if ($silenceNoticeMinutes -gt 0 -and [Math]::Floor($silent.TotalMinutes / $silenceNoticeMinutes) -gt $before) { Show-RipProgress -Progress $ripProgress -Hide }
                $noticesShown = Show-DriveSilence -SilentMinutes $silent.TotalMinutes -NoticeMinutes $silenceNoticeMinutes -LimitMinutes $limit -Shown $before
            }
            if (-not $proc.HasExited -and $silent.TotalMinutes -ge $limit) {
                $failedTrack = Get-NextTrackToRip -CyanripArgs $CyanripArgs -LastCompleted $lastCompletedTrack
                Show-RipProgress -Progress $ripProgress -Hide
                if ($ripStarted) {
                    Write-Host "`n*** SILENCE TIMEOUT: no cyanrip output for $limit minute(s) -- likely stuck on track $failedTrack -- killing ***" -ForegroundColor Red
                    Write-Log "Silence timeout: no cyanrip output for $limit minute(s) after track $lastCompletedTrack -- killing cyanrip (likely stuck on track $failedTrack)"
                } else {
                    Write-Host "`n*** cyanrip has been setting the disc up for $limit minute(s) without starting a track -- killing it (no track is skipped) ***" -ForegroundColor Red
                    Write-Log "Setup timeout: cyanrip printed nothing for $limit minute(s) before track $failedTrack started -- killing cyanrip"
                }
                $killedDueToErrors = $true
                $killedForSilence = $true
                try { $proc.Kill() } catch {}
                break
            }
            Start-Sleep -Milliseconds 50
        }
    }
    } finally {
        if (-not $proc.HasExited) {
            try { $proc.Kill(); Write-Log "cyanrip stopped (script interrupted or failed)" } catch {}
        }
        if ($watching) { Unregister-Event -SourceIdentifier 'ripaudio-disc-out' -ErrorAction SilentlyContinue; Remove-Event -SourceIdentifier 'ripaudio-disc-out' -ErrorAction SilentlyContinue }
    }

    Show-RipProgress -Progress $ripProgress -Hide
    return @{
        ExitCode = $proc.ExitCode
        Output = $outputLines.ToArray()
        Killed = $killedDueToErrors
        KilledForSilence = $killedForSilence
        LastCompletedTrack = $lastCompletedTrack
        RipStarted = $ripStarted
        DiscOut = $discOut
    }
}

# Runs cyanrip and, if the run is killed by the watchdog (cdio errors / silence) or
# crashes outright (native exit code), skips the failed track and resumes the rest -
# both usually mean the same flaky USB/drive connection. Every cyanrip launch path
# goes through here (first run, release re-selection, MusicBrainz retry, continue
# without metadata, CDDB fallback), so a crash on any of them is resumed the same way;
# previously only the first launch was covered. Resume runs reuse the caller's own
# arguments (-N, -R, -P, -b, ...) with -l replaced by the remaining tracks.
function Invoke-CyanripWithAutoResume {
    param([string[]]$CyanripArgs, [string]$WorkDir)

    if ($script:DriveStuck) {
        # It would not even say what is on the disc, so ripping would only wait again
        $script:StuckReason = "Drive $driveLetter could not read the disc: it never said what is on it. Clean the disc or try it in another drive."
        return @{ ExitCode = 1; Output = @(); Killed = $true; KilledForSilence = $true; LastCompletedTrack = 0; RipStarted = $false; DiscOut = $false }
    }
    $result = Start-CyanripWithErrorDetection -CyanripArgs $CyanripArgs -WorkDir $WorkDir
    $silentTracks = 0   # runs in a row that went silent without finishing a track

    # Tracks this launch was asked for: its -l list (resume mode) or, if none, the whole disc.
    $listIdx = [array]::IndexOf($CyanripArgs, '-l')
    $requested = if ($listIdx -ge 0) { @($CyanripArgs[$listIdx + 1] -split ',' | ForEach-Object { [int]$_ }) } else { $null }
    $setupRetriesLeft = 1
    $baseArgs = @()
    for ($i = 0; $i -lt $CyanripArgs.Count; $i++) {
        if ($listIdx -ge 0 -and ($i -eq $listIdx -or $i -eq $listIdx + 1)) { continue }
        $baseArgs += $CyanripArgs[$i]
    }

    while ($result.Killed -or (Test-CyanripCrashExit $result.ExitCode)) {
        if (-not $result.Killed) {
            Write-Host "`ncyanrip crashed (exit $($result.ExitCode)) after track $($result.LastCompletedTrack) -- re-querying the disc for an accurate track count before deciding what's left..." -ForegroundColor Yellow
            Write-Log "cyanrip crashed with exit $($result.ExitCode) after track $($result.LastCompletedTrack) -- re-querying disc fresh"
        }

        if ($result.LastCompletedTrack -gt 0) { $silentTracks = 0 }
        if ($result.KilledForSilence) {
            $silentTracks++
            # Silent from the start for the whole limit: the same drive will not do better
            if (-not $result.RipStarted) { $setupRetriesLeft = 0 }
        }
        if (-not $requested -and ($result.DiscOut -or ($result.KilledForSilence -and -not $result.RipStarted))) {
            # Asking this drive how many tracks there are would only wait again
            if (($result.Output -join "`n") -match 'Disc tracks:\s+(\d+)') { $requested = @(1..[int]$Matches[1]) } else { $requested = @($result.LastCompletedTrack + 1) }
        }

        if (-not $requested) {
            # Re-query the disc fresh rather than trusting "Disc tracks: N" from the run
            # that just failed: a connection dropping mid-TOC-read can make cyanrip see far
            # fewer tracks than the disc has (e.g. "2 instead of 13"), which risks
            # concluding "no more tracks" when several are left. Fall back to the run's own
            # figure only if the live query fails too.
            $total = Get-DiscTrackCount -OutputDir $finalOutputDir -DriveLetter $driveLetter -Fresh
            if (-not $total -and (($result.Output -join "`n") -match 'Disc tracks:\s+(\d+)')) { $total = [int]$Matches[1] }
            if (-not $total) {
                $script:SkippedTracks += ($result.LastCompletedTrack + 1)
                Write-Host "Cannot determine total tracks -- unable to auto-resume" -ForegroundColor Red
                Write-Log "Auto-resume abandoned: track count unknown after track $($result.LastCompletedTrack)"
                break
            }
            $requested = @(1..$total)
        }

        $decision = Get-CyanripResumeDecision -Requested $requested -LastCompleted $result.LastCompletedTrack `
            -RipStarted ([bool]$result.RipStarted) -SetupRetriesLeft $setupRetriesLeft -DiscOut ([bool]$result.DiscOut) -SilentTracks $silentTracks
        if ($decision.Action -eq 'done') { break }
        if ($decision.Action -eq 'stop') {
            $script:StuckReason = if ($result.DiscOut) { "The disc was taken out of $driveLetter before the rip was done. Put it back and rip it again; tracks already saved are kept." }
                elseif ($silentTracks -ge 2) { "Drive $driveLetter hung on one track after another. Clean the disc or try it in another drive, then rip it again; tracks already saved are kept." }
                else { "Drive $driveLetter could not start reading the disc. Clean the disc or try it in another drive, then rip it again." }
            Write-Host $script:StuckReason -ForegroundColor Red
            Write-Log "Auto-resume stopped: $($script:StuckReason) Tracks $($decision.Remaining -join ',') not ripped"
            # Named as not ripped at the end when earlier tracks were saved
            $script:SkippedTracks += $decision.Remaining
            break
        }
        if ($decision.Action -eq 'retry') {
            $setupRetriesLeft--
            $requested = @($decision.Remaining)
            $trackList = $requested -join ","
            Write-Host "`nNo track had started yet - trying the same tracks again ($trackList)..." -ForegroundColor Cyan
            Write-Log "Retrying without skipping (cyanrip never started a track): tracks $trackList"
            $result = Start-CyanripWithErrorDetection -CyanripArgs ($baseArgs + @("-l", $trackList)) -WorkDir $WorkDir
            continue
        }
        $failedTrack = $decision.FailedTrack
        $script:SkippedTracks += $failedTrack
        $requested = @($decision.Remaining)

        if ($requested.Count -eq 0) {
            Write-Host "No more tracks to rip after skipping track $failedTrack" -ForegroundColor Yellow
            break
        }

        $trackList = $requested -join ","
        Write-Host "`nResuming rip from track $($requested[0]) (skipped: $($script:SkippedTracks -join ', '))..." -ForegroundColor Cyan
        Write-Log "Resuming: ripping tracks $trackList (skipped: $($script:SkippedTracks -join ', '))"
        $result = Start-CyanripWithErrorDetection -CyanripArgs ($baseArgs + @("-l", $trackList)) -WorkDir $WorkDir
    }

    return $result
}

# Back up any non-empty audio files already in the output directory. If
# cyanrip fails to read the TOC on a damaged disc it opens (and thereby
# truncates) output files BEFORE it fails, which destroys any existing
# good tracks from a prior successful rip. Backing them up lets us
# restore on failure so the user does not lose work.
$script:PreRipBackupDir = $null
$preRipAudio = @(Get-ChildItem -LiteralPath $finalOutputDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav",".aac") } | Where-Object { $_.Length -gt 0 })
if ($preRipAudio.Count -gt 0) {
    $script:PreRipBackupDir = Join-Path $env:TEMP ("ripaudio-backup-" + [guid]::NewGuid().ToString('N').Substring(0,8))
    try {
        New-Item -ItemType Directory -Path $script:PreRipBackupDir -Force | Out-Null
        foreach ($f in $preRipAudio) {
            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $script:PreRipBackupDir $f.Name) -Force
        }
        Write-Log "Backed up $($preRipAudio.Count) existing non-empty audio file(s) to $script:PreRipBackupDir"
    } catch {
        Write-Host "Could not back up existing audio files: $_" -ForegroundColor Yellow
        Write-Log "Backup failed: $_"
        $script:PreRipBackupDir = $null
    }
}

Push-Location -LiteralPath $parentDir
try {
    $result = Invoke-CyanripWithAutoResume -CyanripArgs $cyanripArgs -WorkDir $parentDir

    $cyanripExitCode = $result.ExitCode
    $cyanripOutput = $result.Output

    # Show summary of skipped tracks
    if ($script:SkippedTracks.Count -gt 0) {
        Write-Host "`nWARNING: $($script:SkippedTracks.Count) track(s) could not be ripped: $($script:SkippedTracks -join ', ')" -ForegroundColor Yellow
        Write-Log "Tracks not ripped: $($script:SkippedTracks -join ', ')"
    }
} catch {
    Pop-Location
    Stop-WithError -Step "STEP 1/4: cyanrip" -Message "Failed to execute cyanrip: $_"
}
Pop-Location

$cyanripOutputText = $cyanripOutput -join "`n"

# Check if multiple MusicBrainz releases were found - prompt user to select
if ($cyanripOutputText -match "Multiple releases found" -and $cyanripOutputText -match "Please specify which release") {
    Write-Host "`n" -NoNewline

    # Parse the release options from the output
    $releases = @()
    foreach ($line in $cyanripOutput) {
        if ($line -match '^\s*(\d+)\s+\(ID:\s*([a-f0-9-]+)\):\s*(.+)$') {
            $releases += @{
                Index = $Matches[1]
                UUID = $Matches[2]
                Description = $Matches[3].Trim()
            }
        }
    }

    if ($releases.Count -gt 0) {
        # Fetch track info for each release to help differentiate versions
        Write-Host "Fetching track details for each release..." -ForegroundColor Gray
        $pickerDiscId = if ($cyanripOutputText -match 'for DiscID\s+(\S+?):') { $Matches[1] } else { $script:KnownDiscId }
        $pickerDetails = Get-ReleasePickerDetails -DiscId $pickerDiscId -ReleaseIds @($releases | ForEach-Object { $_.UUID })
        foreach ($rel in $releases) {
            $trackResp = $pickerDetails[$rel.UUID]
            if (-not $trackResp) { continue }
            $rel.Artist = Get-ReleaseArtistCredit -Release $trackResp
            $medium = Get-ReleaseDiscMedium -Release $trackResp -DiscId $pickerDiscId
            if ($medium) {
                $rel.TrackCount = $medium.'track-count'
                if ($medium.tracks -and @($medium.tracks).Count -gt 0) {
                    $rel.FirstTrack = @($medium.tracks)[0].title
                    $rel.LastTrack = @($medium.tracks)[-1].title
                }
            }
        }

        Write-Host "Select a release:" -ForegroundColor Cyan
        foreach ($rel in $releases) {
            $info = "  $($rel.Index): "
            if ($rel.Artist) { $info += "$($rel.Artist) - " }
            $info += $rel.Description
            if ($rel.TrackCount) {
                $info += " | $($rel.TrackCount) tracks"
                if ($rel.FirstTrack -and $rel.LastTrack) {
                    $info += " (Track 1: $($rel.FirstTrack) ... Last track: $($rel.LastTrack))"
                }
            }
            Write-Host $info -ForegroundColor White
        }
        Write-Host ""

        if ($script:IsProcessingQueue) {
            # Auto-pick first release in ProcessQueue mode
            $choice = "1"
            Write-Host "ProcessQueue mode: auto-selecting release 1" -ForegroundColor Yellow
        } else {
            Show-QuestionHint
            $validChoice = $false
            while (-not $validChoice) {
                $choice = Read-Host "Enter release number (1-$($releases.Count))"
                if ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $releases.Count) {
                    $validChoice = $true
                } else {
                    Write-Host "Invalid choice. Please enter a number between 1 and $($releases.Count)" -ForegroundColor Yellow
                }
            }
        }

        Write-Host "`nUsing release $choice..." -ForegroundColor Green
        Write-Log "User selected release $choice"

        # Re-run cyanrip with -R argument from parent directory
        $cyanripArgs += @("-R", $choice)
        $cmdDisplay = "cyanrip -D `"$albumFolder`" -o $format -d $driveLetter -s 0 -R $choice"
        Write-Host "Command: $cmdDisplay" -ForegroundColor Gray
        Write-Log "cyanrip command (with release): $cmdDisplay"

        Push-Location -LiteralPath $parentDir
        try {
            $result = Invoke-CyanripWithAutoResume -CyanripArgs $cyanripArgs -WorkDir $parentDir
            $cyanripExitCode = $result.ExitCode
            $cyanripOutput = $result.Output
        } catch {
            Pop-Location
            Stop-WithError -Step "STEP 1/4: cyanrip" -Message "Failed to execute cyanrip: $_"
        }
        Pop-Location

        $cyanripOutputText = $cyanripOutput -join "`n"
    }
}

# Check if MusicBrainz connection failed - offer retry or continue without
if ($cyanripExitCode -ne 0 -and ($cyanripOutputText -match "MusicBrainz query failed" -or $cyanripOutputText -match "Connection failed")) {
    Write-Host "`nMusicBrainz connection failed." -ForegroundColor Yellow

    if ($RequireMusicBrainz) {
        Stop-WithError -Step "STEP 1/4: cyanrip" -Message "MusicBrainz connection failed and -RequireMusicBrainz is set"
    }

    Show-MusicBrainzBusyHelp

    $validChoice = $false
    while (-not $validChoice) {
        $retryChoice = Read-ChoiceWithTimeout -Prompt "Choice (C/r/q)" -Keys "C","R","Q" -Default "C"
        if ($retryChoice -match "^[Rr]") {
            $validChoice = $true
            Write-Host "`nRetrying MusicBrainz connection..." -ForegroundColor Green
            Write-Log "User chose to retry MusicBrainz connection"

            Push-Location -LiteralPath $parentDir
            try {
                $result = Invoke-CyanripWithAutoResume -CyanripArgs $cyanripArgs -WorkDir $parentDir
                $cyanripExitCode = $result.ExitCode
                $cyanripOutput = $result.Output
            } catch {
                Pop-Location
                Stop-WithError -Step "STEP 1/4: cyanrip" -Message "Failed to execute cyanrip: $_"
            }
            Pop-Location
            $cyanripOutputText = $cyanripOutput -join "`n"

            # If still failing with connection error, loop back
            if ($cyanripExitCode -ne 0 -and ($cyanripOutputText -match "MusicBrainz query failed" -or $cyanripOutputText -match "Connection failed")) {
                $validChoice = $false
                Write-Host "`nStill failing." -ForegroundColor Yellow
                Show-MusicBrainzBusyHelp
            }
        } elseif ($retryChoice -eq "" -or $retryChoice -match "^[Cc]") {
            $validChoice = $true
            Write-Host "`nContinuing without MusicBrainz metadata - fix the track names after ripping (search-metadata.ps1, Mp3tag)." -ForegroundColor Green
            Write-Log "User chose to continue without MusicBrainz metadata (connection failed)"
            $skipMusicBrainz = $true
            $script:MetadataSource = "Generic"

            $cyanripArgs += @("-N")
            Push-Location -LiteralPath $parentDir
            try {
                $result = Invoke-CyanripWithAutoResume -CyanripArgs $cyanripArgs -WorkDir $parentDir
                $cyanripExitCode = $result.ExitCode
                $cyanripOutput = $result.Output
            } catch {
                Pop-Location
                Stop-WithError -Step "STEP 1/4: cyanrip" -Message "Failed to execute cyanrip: $_"
            }
            Pop-Location
            $cyanripOutputText = $cyanripOutput -join "`n"
        } elseif ($retryChoice -match "^[Qq]") {
            $validChoice = $true
            Stop-WithError -Step "STEP 1/4: cyanrip" -Message "User cancelled due to MusicBrainz connection failure"
        } else {
            Write-Host "Invalid choice. Enter R, C, or Q" -ForegroundColor Yellow
        }
    }
}

# Check if disc not found in MusicBrainz (or only a stub) - try CDDB fallback, then offer generic names
if ($cyanripExitCode -ne 0 -and ($cyanripOutputText -match "Unable to find release info" -or $cyanripOutputText -match "DiscID has a matching stub")) {
    Write-Host "`nDisc not found in MusicBrainz database." -ForegroundColor Yellow

    if ($RequireMusicBrainz) {
        Stop-WithError -Step "STEP 1/4: cyanrip" -Message "Disc not found in MusicBrainz and -RequireMusicBrainz is set"
    }

    # Try CDDB fallback before falling back to generic names
    Write-Host "Searching CDDB (gnudb.org) for disc info..." -ForegroundColor Yellow
    Write-Log "Attempting CDDB fallback lookup..."
    $script:CddbResult = Search-CDDB -CyanripOutput $cyanripOutputText -AlbumName $album -ArtistName $artist

    if ($script:CddbResult) {
        Write-Host "CDDB match found!" -ForegroundColor Green
        Write-Host "  Artist: $($script:CddbResult.Artist)" -ForegroundColor White
        Write-Host "  Album:  $($script:CddbResult.Album)" -ForegroundColor White
        Write-Host "  Tracks: $($script:CddbResult.Tracks.Count)" -ForegroundColor White
        foreach ($i in 0..([math]::Min($script:CddbResult.Tracks.Count, 5) - 1)) {
            Write-Host "    $("{0:D2}" -f ($i+1)). $($script:CddbResult.Tracks[$i])" -ForegroundColor Gray
        }
        if ($script:CddbResult.Tracks.Count -gt 5) {
            Write-Host "    ... and $($script:CddbResult.Tracks.Count - 5) more" -ForegroundColor Gray
        }
        Write-Log "CDDB match: $($script:CddbResult.Artist) - $($script:CddbResult.Album) ($($script:CddbResult.Tracks.Count) tracks)"

        # Continue with -N flag (CDDB names will be applied after rip)
        Write-Host "`nContinuing with CDDB metadata..." -ForegroundColor Green
        $skipMusicBrainz = $true
        $script:MetadataSource = "CDDB"
        $cyanripArgs += @("-N")
        $cmdDisplay = "cyanrip -D `"$albumFolder`" -o $format -d $driveLetter -s 0 -N"
        Write-Host "Command: $cmdDisplay" -ForegroundColor Gray
        Write-Log "cyanrip command (CDDB fallback, no MB): $cmdDisplay"

        Push-Location -LiteralPath $parentDir
        try {
            $result = Invoke-CyanripWithAutoResume -CyanripArgs $cyanripArgs -WorkDir $parentDir
            $cyanripExitCode = $result.ExitCode
            $cyanripOutput = $result.Output
        } catch {
            Pop-Location
            Stop-WithError -Step "STEP 1/4: cyanrip" -Message "Failed to execute cyanrip: $_"
        }
        Pop-Location

        $cyanripOutputText = $cyanripOutput -join "`n"
    } else {
        Write-Host "CDDB: No match found" -ForegroundColor Yellow
        Write-Log "CDDB fallback: no match found"
        Write-Host "Track names will be generic (01 - Track 01, etc.)" -ForegroundColor Yellow
        Write-Host ""

        if ($script:IsProcessingQueue) {
            # Auto-continue in ProcessQueue mode
            $continueChoice = "y"
        } else {
            $continueChoice = Read-Host "Continue without metadata and fix after ripping? (Y/n)"
        }
        if ($continueChoice -eq "" -or $continueChoice -match "^[Yy]") {
            Write-Host "`nContinuing without MusicBrainz metadata - fix the track names after ripping (search-metadata.ps1, Mp3tag)." -ForegroundColor Green
            Write-Log "User chose to continue without MusicBrainz metadata"
            $skipMusicBrainz = $true
            $script:MetadataSource = "Generic"

            # Re-run cyanrip with -N flag to skip metadata requirement
            $cyanripArgs += @("-N")
            $cmdDisplay = "cyanrip -D `"$albumFolder`" -o $format -d $driveLetter -s 0 -N"
            Write-Host "Command: $cmdDisplay" -ForegroundColor Gray
            Write-Log "cyanrip command (no metadata): $cmdDisplay"

            Push-Location -LiteralPath $parentDir
            try {
                $result = Invoke-CyanripWithAutoResume -CyanripArgs $cyanripArgs -WorkDir $parentDir
                $cyanripExitCode = $result.ExitCode
                $cyanripOutput = $result.Output
            } catch {
                Pop-Location
                Stop-WithError -Step "STEP 1/4: cyanrip" -Message "Failed to execute cyanrip: $_"
            }
            Pop-Location

            $cyanripOutputText = $cyanripOutput -join "`n"
        }
    }
}

# Check post-rip state. A non-zero exit code alone is not enough to abort:
# cyanrip often exits 1 when resume is requested on an unreadable TOC even
# after it successfully ripped most of the disc on the first pass. Prefer
# "did any audio actually land on disk" over the exit code -- if we have
# at least one non-empty audio file we proceed with the partial rip and
# only warn. We hard-abort only when nothing was ripped at all.
$postRipAudio = Get-ChildItem -LiteralPath $finalOutputDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav",".aac") }
$postRipNonEmpty = @($postRipAudio | Where-Object { $_.Length -gt 0 })
# Size alone isn't enough either -- a mid-write USB disconnect can leave a file with
# nonzero size that still isn't valid audio (e.g. FLAC__METADATA_CHAIN_STATUS_NOT_A_
# FLAC_FILE on a truncated container). Reuse the same Test-TrackIntegrity check the
# resume-detection path already trusts, so a corrupt-but-nonzero track is caught here
# instead of sailing through renaming/tagging into a "COMPLETE!" summary that doesn't
# reflect what's actually on disk.
$script:CorruptTracks = @()
$script:MissingTracks = @()
$postRipValid = @($postRipNonEmpty | Where-Object { Test-TrackIntegrity -FilePath $_.FullName })
$postRipCorrupt = @($postRipAudio | Where-Object { $_.FullName -notin @($postRipValid | ForEach-Object { $_.FullName }) })

# Restore any pre-rip audio files that cyanrip destroyed (truncated to 0
# bytes) before failing. For each backed-up file, if the corresponding
# file in the output directory is missing or 0 bytes, copy the backup
# back. Tracks cyanrip successfully re-ripped are left alone.
if ($script:PreRipBackupDir -and (Test-Path -LiteralPath $script:PreRipBackupDir)) {
    $restored = 0
    foreach ($bk in Get-ChildItem -LiteralPath $script:PreRipBackupDir -File) {
        $target = Join-Path $finalOutputDir $bk.Name
        $currentSize = if (Test-Path -LiteralPath $target) { (Get-Item -LiteralPath $target).Length } else { -1 }
        if ($currentSize -le 0) {
            try {
                Copy-Item -LiteralPath $bk.FullName -Destination $target -Force
                $restored++
            } catch {
                Write-Log "Failed to restore $($bk.Name) from backup: $_"
            }
        }
    }
    if ($restored -gt 0) {
        Write-Host "Restored $restored existing audio file(s) that were destroyed by the failed rip attempt." -ForegroundColor Yellow
        Write-Log "Restored $restored audio file(s) from pre-rip backup"
        # Refresh the post-rip state now that files have been restored
        $postRipAudio = Get-ChildItem -LiteralPath $finalOutputDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav",".aac") }
        $postRipNonEmpty = @($postRipAudio | Where-Object { $_.Length -gt 0 })
        $postRipValid = @($postRipNonEmpty | Where-Object { Test-TrackIntegrity -FilePath $_.FullName })
        $postRipCorrupt = @($postRipAudio | Where-Object { $_.FullName -notin @($postRipValid | ForEach-Object { $_.FullName }) })
    }
    try { Remove-Item -LiteralPath $script:PreRipBackupDir -Recurse -Force -ErrorAction Stop } catch { Write-Log "Could not remove backup dir $($script:PreRipBackupDir): $_" }
    $script:PreRipBackupDir = $null
}

if ($postRipValid.Count -eq 0) {
    # Nothing usable ripped -- fail hard with the best diagnostic we can muster
    $silentFailureMessage = if ($script:StuckReason) {
        $script:StuckReason
    } elseif ($cyanripOutputText -match "no disc" -or $cyanripOutputText -match "no medium" -or $cyanripOutputText -match "drive is empty") {
        "No disc in drive $driveLetter - please insert an audio CD"
    } elseif ($cyanripOutputText -match "not an audio" -or $cyanripOutputText -match "data disc") {
        "Disc in $driveLetter is not an audio CD"
    } elseif ($cyanripOutputText -match "Unable to open device") {
        # cyanrip senses the drive but libcdio can't open it: either another app holds it,
        # or the disc isn't an audio CD (a DVD/data disc also triggers the bogus
        # "number of minutes (255) truncated" warning just before this).
        "Drive $driveLetter is either busy or doesn't contain an audio CD"
    } elseif ($cyanripOutputText -match "drive not found" -or $cyanripOutputText -match "cannot open") {
        "Could not access drive $driveLetter - verify drive letter is correct"
    } elseif ($cyanripOutputText -match 'could not read TOC|Invalid number of tracks|Could not determine disc ID') {
        "cyanrip could not read the disc TOC -- disc may be dirty, damaged, or the wrong type. Try cleaning the disc, trying another drive, or checking the USB connection."
    } elseif ($postRipAudio.Count -gt 0) {
        # No manual deletion needed - re-running this same command with the disc back
        # in the drive hits the existing-directory resume path (see README "Resuming
        # Interrupted Rips"), which detects these corrupt/zero-byte files via the same
        # Test-TrackIntegrity check, treats them as missing, and cleans them up itself.
        "cyanrip produced $($postRipAudio.Count) corrupt/zero-byte file(s) and nothing valid - likely a dropped drive connection mid-rip. Re-run this same command with the disc still in the drive; the script will detect the failed attempt and offer to clean up and retry."
    } elseif ($cyanripExitCode -ne 0) {
        "cyanrip exited with code $cyanripExitCode and produced no audio files. Check the cyanrip output above for errors."
    } else {
        "cyanrip exited with code 0 but produced no audio files in $finalOutputDir -- the rip silently failed. Check the cyanrip output above for errors."
    }
    Write-Host "`nERROR: $silentFailureMessage" -ForegroundColor Red
    Write-Log "Silent cyanrip failure: $silentFailureMessage"
    Remove-EmptyRipFiles $finalOutputDir -AndFolder
    Stop-WithError -Step "STEP 1/4: cyanrip" -Message $silentFailureMessage
} else {
    if ($cyanripExitCode -ne 0) {
        # Partial rip -- some audio landed on disk but cyanrip reported a
        # non-zero exit (typically from the resume pass hitting an unreadable
        # sector). Warn the user but keep what we have and continue to the
        # rest of the pipeline; they'd rather have 13/17 tracks than nothing.
        Write-Host "`nWARNING: cyanrip exited with code $cyanripExitCode but $($postRipValid.Count) track(s) were ripped successfully." -ForegroundColor Yellow
        Write-Host "Continuing with partial rip -- damaged tracks (if any) will be missing from the output." -ForegroundColor Yellow
        Write-Log "Partial rip accepted: exit=$cyanripExitCode, $($postRipValid.Count) valid audio file(s) in $finalOutputDir"
    }
    if ($postRipCorrupt.Count -gt 0) {
        # Deliberately checked independently of the exit-code branch above - cyanrip
        # can exit 0 while still leaving a corrupt/zero-byte track behind (a USB
        # disconnect doesn't always make cyanrip itself report failure), so this must
        # not be conditional on a non-zero exit code or it silently slips through into
        # a "COMPLETE!" summary that doesn't reflect what's actually on disk.
        $corruptNames = ($postRipCorrupt | ForEach-Object { $_.Name }) -join ", "
        Write-Host "`nWARNING: $($postRipCorrupt.Count) file(s) are corrupt or zero-byte and will NOT be usable: $corruptNames" -ForegroundColor Red
        Write-Host "This usually means the drive connection dropped partway through that track. Re-run this same command with the disc still in the drive to resume just the affected track(s)." -ForegroundColor Yellow
        Write-Log "Corrupt/zero-byte post-rip file(s): $corruptNames"
        $script:CorruptTracks = $postRipCorrupt.Name
    }

    # Having some valid files isn't the same as having the whole disc: a crash after
    # track 2 of 10 used to end in "Partial rip accepted" and a COMPLETE summary with 2
    # tracks. Compare the track numbers on disk against the disc's real track count
    # (queried live, since a crashed run's cue file can be wrong) and record anything
    # missing that wasn't already reported as skipped.
    $script:DiscTrackTotal = Get-DiscTrackCount -OutputDir $finalOutputDir -DriveLetter $driveLetter -Fresh
    if ($script:DiscTrackTotal) {
        $foundTrackNums = @($postRipValid | ForEach-Object {
            $nameParts = Get-TrackNameParts -BaseName $_.BaseName -Book $(if ($Audiobook) { $safeAlbum })
            if ($nameParts) { $nameParts.Track }
        } | Sort-Object -Unique)
        if ($foundTrackNums.Count -gt 0) {
            $script:MissingTracks = @(1..$script:DiscTrackTotal | Where-Object { $_ -notin $foundTrackNums -and $_ -notin $script:SkippedTracks })
        }
        if ($script:MissingTracks.Count -gt 0) {
            Write-Host "`nWARNING: only $($foundTrackNums.Count) of $($script:DiscTrackTotal) tracks are on disk - missing: $($script:MissingTracks -join ', ')" -ForegroundColor Red
            Write-Host "Re-run this same command with the disc still in the drive to rip just the missing tracks." -ForegroundColor Yellow
            Write-Log "Incomplete rip: $($foundTrackNums.Count)/$($script:DiscTrackTotal) tracks on disk, missing $($script:MissingTracks -join ', ') (cyanrip exit $cyanripExitCode)"
        }
    } else {
        Write-Log "Could not query the disc's track count after the rip - completeness check skipped"
    }
}

Write-Host "`ncyanrip complete!" -ForegroundColor Green
Write-Timestamp "Step 1 complete"
Write-Log "STEP 1/4: cyanrip complete"

# Parse AccurateRip results
$arResults = Parse-AccurateRipResults -Output $cyanripOutputText

# Display AR summary
if ($arResults.DbStatus -eq "found") {
    if ($arResults.TracksVerified -ge 0) {
        $arColor = if ($arResults.TracksVerified -eq $arResults.TracksTotal) { "Green" } else { "Yellow" }
        Write-Host "AccurateRip: $($arResults.TracksVerified)/$($arResults.TracksTotal) tracks verified" -ForegroundColor $arColor
        if ($arResults.TracksPartial -gt 0) {
            Write-Host "  ($($arResults.TracksPartial) partially accurate)" -ForegroundColor Yellow
        }
    }
} elseif ($arResults.DbStatus -eq "not found") {
    Write-Host "AccurateRip: disc not in database" -ForegroundColor Yellow
} elseif ($arResults.DbStatus -eq "disabled") {
    # Say nothing - user explicitly disabled it
} elseif ($arResults.DbStatus -ne "unknown") {
    Write-Host "AccurateRip: $($arResults.DbStatus)" -ForegroundColor Yellow
}

# Log AR results
Write-Log "AccurateRip DB status: $($arResults.DbStatus)"
if ($arResults.TracksVerified -ge 0) {
    Write-Log "AccurateRip: $($arResults.TracksVerified)/$($arResults.TracksTotal) tracks verified"
    if ($arResults.TracksPartial -gt 0) {
        Write-Log "AccurateRip: $($arResults.TracksPartial) partially accurate"
    }
}

# ========== DATA ERROR HANDLING ==========
# Parse cyanrip output for per-track data errors and prompt user to retry or skip
$script:DataErrorTracks = @()
$dataErrorTracks = Parse-TrackDataErrors -Output $cyanripOutputText

if ($dataErrorTracks.Count -gt 0) {
    Write-Host "`nDATA ERRORS DETECTED on $($dataErrorTracks.Count) track(s): $($dataErrorTracks -join ', ')" -ForegroundColor Red
    Write-Log "Data errors detected on tracks: $($dataErrorTracks -join ', ')"

    foreach ($errorTrack in $dataErrorTracks) {
        $trackPadded = "{0:D2}" -f $errorTrack

        if ($script:IsProcessingQueue) {
            # Auto-skip in ProcessQueue mode
            Write-Host "  Track ${trackPadded}: DATA ERROR -- auto-skipping (queue mode)" -ForegroundColor Yellow
            Write-Log "Track ${trackPadded}: data error, auto-skipped (queue mode)"
            $script:DataErrorTracks += $errorTrack
        } else {
            Show-QuestionHint
            $resolved = $false
            while (-not $resolved) {
                Write-Host ""
                Write-Host "  Track $trackPadded has data errors." -ForegroundColor Yellow
                Write-Host "    [R] Retry -- eject disc, clean/reinsert, re-rip this track" -ForegroundColor White
                Write-Host "    [S] Skip  -- mark as _DATA_ERROR and continue to next track" -ForegroundColor White
                Write-Host ""
                $errChoice = Read-Host "  Choice (R/s)"

                if ($errChoice -eq "" -or $errChoice -match "^[Rr]") {
                    # Eject disc for cleaning
                    Write-Host "  Ejecting disc for cleaning..." -ForegroundColor Yellow
                    try {
                        $driveEject = New-Object -comObject Shell.Application
                        $driveEject.Namespace(17).ParseName($driveLetter).InvokeVerb("Eject")
                    } catch {}

                    Read-Host "  Clean the disc and reinsert it, then press Enter to retry"

                    # Wait for drive to become ready
                    Write-Host "  Waiting for disc..." -ForegroundColor Gray
                    $driveReady = $false
                    for ($w = 0; $w -lt 30; $w++) {
                        Start-Sleep -Seconds 1
                        if (Test-Path -LiteralPath $driveLetter) {
                            $driveReady = $true
                            break
                        }
                    }
                    if (-not $driveReady) {
                        Write-Host "  Drive not ready after 30 seconds." -ForegroundColor Yellow
                        continue
                    }

                    # Re-rip just this track using -l flag
                    Write-Host "  Re-ripping track $trackPadded..." -ForegroundColor Cyan
                    $retryArgs = @(
                        "-D", $albumFolder,
                        "-o", $format,
                        "-d", $driveLetter,
                        "-s", "0",
                        "-l", "$errorTrack"
                    )
                    if ($Quality -gt 0 -and $hasLossy) { $retryArgs += @("-b", "$Quality") }
                    if ($skipMusicBrainz) { $retryArgs += @("-N") }
                    if ($script:ReleaseChoice) { $retryArgs += @("-R", $script:ReleaseChoice) }

                    Write-Log "Retrying track ${trackPadded}: cyanrip -l $errorTrack"

                    Push-Location -LiteralPath $parentDir
                    try {
                        $retryResult = Start-CyanripWithErrorDetection -CyanripArgs $retryArgs -WorkDir $parentDir
                        $retryExitCode = $retryResult.ExitCode
                        $retryOutput = $retryResult.Output -join "`n"
                        if ($retryResult.Killed) {
                            Write-Host "  Track $trackPadded still unreadable -- skipping" -ForegroundColor Yellow
                        }
                    } catch {
                        Pop-Location
                        Write-Host "  Retry failed: $_" -ForegroundColor Red
                        continue
                    }
                    Pop-Location

                    # Check if retry had errors too
                    $retryErrors = Parse-TrackDataErrors -Output $retryOutput
                    if ($retryExitCode -eq 0 -and $retryErrors.Count -eq 0) {
                        Write-Host "  Track $trackPadded re-ripped successfully!" -ForegroundColor Green
                        Write-Log "Track ${trackPadded}: retry successful"
                        $resolved = $true
                    } else {
                        Write-Host "  Track $trackPadded still has errors after retry." -ForegroundColor Yellow
                        # Loop back to prompt again
                    }
                } elseif ($errChoice -match "^[Ss]") {
                    Write-Host "  Track ${trackPadded}: marked for _DATA_ERROR suffix" -ForegroundColor Yellow
                    Write-Log "Track ${trackPadded}: data error, user chose to skip"
                    $script:DataErrorTracks += $errorTrack
                    $resolved = $true
                } else {
                    Write-Host "  Invalid choice. Enter R or S" -ForegroundColor Yellow
                }
            }
        }
    }
}

# Rename tracks if they have generic names (no MusicBrainz metadata)
# Format: "## - Artist - Album" e.g. "01 - John Martyn - Solid Air"
$audioExtensions = @("*.flac", "*.mp3", "*.opus", "*.m4a", "*.wav")
$rippedTracks = @()
foreach ($ext in $audioExtensions) {
    $files = Get-ChildItem -LiteralPath $finalOutputDir -Filter $ext -ErrorAction SilentlyContinue
    if ($files -and $files.Count -gt 0) {
        $rippedTracks = $files
        break
    }
}

$hasGenericNames = @($rippedTracks | Where-Object { Test-GenericTrackName $_.BaseName }).Count -gt 0

# A rip that ran without MusicBrainz (typically a resume while the API was down) comes
# out as "NN - Unknown track". If an earlier run in this folder already identified the
# release (RELEASEID in .discid), or the disc ID maps to exactly one release, fetch the
# titles now - MusicBrainz is often back by the time the rip finishes - and feed them
# through the same rename/tag path CDDB titles use.
$script:TitleSource = "CDDB"
# The disc cyanrip really read: known now even when nothing identified it before the rip, and
# not always the one -DiscInfo or .discid was about (another CD may have been put in since).
$readDiscId = Get-CyanripDiscId -Lines @($cyanripOutput | ForEach-Object { "$_" -split "`r?`n" })
if ($readDiscId -and $readDiscId -ne $script:KnownDiscId) {
    if ($script:KnownDiscId) {
        Write-Log "The disc read ($readDiscId) is not the one known before the rip ($($script:KnownDiscId)): its names are not used"
        $script:DiscoveryTitles = $null
        $script:KnownReleaseId = $null
    }
    $script:KnownDiscId = $readDiscId
    if (Test-Path -LiteralPath $finalOutputDir) {
        "DISCID=$readDiscId" | Set-Content -LiteralPath $discIdFile -Encoding UTF8
    }
}
# Names saved before the rip (the release picked in the picker, or gnudb) - no network.
# Only when the count matches the disc, so a wrong medium never names the files.
if ($rippedTracks.Count -gt 0 -and $skipMusicBrainz -and $hasGenericNames -and -not $script:CddbResult -and $script:DiscoveryTitles) {
    $dt = $script:DiscoveryTitles
    if ($dt.Tracks.Count -gt 0 -and (-not $script:DiscTrackTotal -or $dt.Tracks.Count -eq $script:DiscTrackTotal)) {
        $script:CddbResult = $dt
        $script:TitleSource = $dt.Source
        $script:MetadataSource = if ($dt.Source -eq 'CDDB') { 'CDDB' } elseif ($script:TrackLengthMatch) { 'MusicBrainz (track lengths)' } else { 'MusicBrainz (saved before the rip)' }
        Write-Host "`nUsing the $($dt.Tracks.Count) track names saved before the rip ($($dt.Source)): $($dt.Artist) - $($dt.Album)" -ForegroundColor Green
        Write-Log "Using track names saved at discovery ($($dt.Source), $($dt.Tracks.Count) tracks)"
    } else {
        Write-Log "Saved discovery names not used: $($dt.Tracks.Count) names vs $($script:DiscTrackTotal) tracks on the disc"
    }
}
if ($rippedTracks.Count -gt 0 -and $skipMusicBrainz -and $hasGenericNames -and -not $script:CddbResult -and ($script:KnownReleaseId -or $script:KnownDiscId)) {
    Write-Host "`nLooking up track titles for the already-identified disc..." -ForegroundColor Yellow
    $recovered = Get-MusicBrainzTrackTitles -ReleaseId $script:KnownReleaseId -DiscId $script:KnownDiscId -TrackCount $script:DiscTrackTotal -NoQuestions:$Unattended
    if ($recovered -and $recovered.Tracks.Count -gt 0 -and (-not $script:DiscTrackTotal -or $recovered.Tracks.Count -eq $script:DiscTrackTotal)) {
        $script:CddbResult = $recovered
        $script:TitleSource = "MusicBrainz"
        $script:MetadataSource = "MusicBrainz (after rip)"
        Write-Host "Found $($recovered.Tracks.Count) titles: $($recovered.Artist) - $($recovered.Album)" -ForegroundColor Green
        Write-Log "Recovered $($recovered.Tracks.Count) track titles after a no-MusicBrainz rip (release $($script:KnownReleaseId), disc $($script:KnownDiscId))"
    } else {
        Write-Host "Titles not available - generic names kept for new tracks; existing titled tracks are left as they are" -ForegroundColor Gray
        Write-Log "Post-rip title lookup found nothing usable"
    }
}
# Disc N of a set whose other disc was identified: take medium N of that release when
# every track length matches (see Get-SiblingDiscTitles).
if ($rippedTracks.Count -gt 0 -and $skipMusicBrainz -and $hasGenericNames -and -not $script:CddbResult) {
    $sibling = Get-SiblingDiscTitles -OutputDir $finalOutputDir -DiscNumber $script:SetDisc -Files $rippedTracks
    if ($sibling) {
        $script:CddbResult = $sibling
        $script:TitleSource = "MusicBrainz"
        $script:MetadataSource = $sibling.Source
        Write-Host "`nThis is disc $($sibling.DiscNumber) of $($sibling.Artist) - $($sibling.Album) (found from another disc of the set; all $($sibling.Tracks.Count) track lengths match)" -ForegroundColor Green
        Write-Log "Sibling disc match: release $($sibling.ReleaseId) disc $($sibling.DiscNumber), $($sibling.Tracks.Count) tracks, lengths match"
        $idFile = Join-Path $finalOutputDir '.discid'
        if ((Test-Path -LiteralPath $idFile) -and -not (Select-String -LiteralPath $idFile -Pattern '^RELEASEID=' -Quiet)) {
            Add-Content -LiteralPath $idFile -Value "RELEASEID=$($sibling.ReleaseId)"
        }
        # Offer the link that adds this disc ID to the release, so the next rip matches.
        $ripLog = Get-ChildItem -LiteralPath $finalOutputDir -Filter *.log -File -ErrorAction SilentlyContinue |
            Where-Object { (Get-Content -LiteralPath $_.FullName -TotalCount 1) -match '^cyanrip ' } | Select-Object -First 1
        $attachUrl = if ($ripLog) { Get-MusicBrainzAttachUrl -LogLines (Get-Content -LiteralPath $ripLog.FullName) }
        if ($attachUrl) {
            Write-Host "  MusicBrainz does not know this disc ID yet. To add it to the release (needs a MusicBrainz login):" -ForegroundColor Gray
            Write-Host "  $attachUrl" -ForegroundColor Cyan
            Write-Log "MusicBrainz attach link: $attachUrl"
        }
    }
}

if ($rippedTracks.Count -gt 0 -and ($skipMusicBrainz -or $hasGenericNames)) {
    if ($script:CddbResult -and $script:CddbResult.Tracks.Count -gt 0) {
        # Use CDDB (or post-rip MusicBrainz) track names for renaming
        Write-Host "`nRenaming tracks with $($script:TitleSource) metadata..." -ForegroundColor Yellow

        foreach ($track in ($rippedTracks | Sort-Object { if ($_.BaseName -match '^(\d+)') { [int]$Matches[1] } else { 999 } }, Name)) {
            if ($track.BaseName -match '^(\d{1,2})(?=\s*-\s|$)') {
                $trackNum = [int]$Matches[1]
                $trackIdx = $trackNum - 1
                $trackTitle = if ($trackIdx -lt $script:CddbResult.Tracks.Count) { $script:CddbResult.Tracks[$trackIdx] } else { "Track $($Matches[1])" }
                $newName = "{0:D2} - {1}{2}" -f [int]$Matches[1], $trackTitle, $track.Extension

                # Sanitize filename (remove invalid characters)
                $newName = $newName -replace '[\\/:*?"<>|]', '_'

                $newPath = Join-Path $finalOutputDir $newName

                if ($track.FullName -ne $newPath) {
                    try {
                        Rename-Item -LiteralPath $track.FullName -NewName $newName -ErrorAction Stop
                        Write-Host "  Renamed: $($track.Name) -> $newName" -ForegroundColor Gray
                        Write-Log "Renamed ($($script:TitleSource)): $($track.Name) -> $newName"
                    } catch {
                        Write-Host "  Failed to rename: $($track.Name)" -ForegroundColor Yellow
                        Write-Log "WARNING: Failed to rename $($track.Name): $_"
                    }
                }
            }
        }
        Write-Host "Track renaming complete ($($script:TitleSource))" -ForegroundColor Green
    } elseif ($Audiobook) {
        # No track names: they are named after the book further down
        Write-Log "No track names found - files get the book's name and their number"
    } else {
        # No CDDB data - rename using script params (generic: ## - Artist - Album)
        Write-Host "`nRenaming tracks with disc details..." -ForegroundColor Yellow

        $namingArtist = if ($artist) { $artist } else { "Unknown Artist" }
        $namingAlbum = $album

        # Only placeholder names: on a resume, tracks ripped by an earlier run already
        # carry real titles and must not be flattened to "NN - Artist - Album".
        foreach ($track in ($rippedTracks | Where-Object { Test-GenericTrackName $_.BaseName } | Sort-Object Name)) {
            if ($track.BaseName -match '^(\d{1,2})(?=\s*-\s|$)') {
                $trackNum = "{0:D2}" -f [int]$Matches[1]
                $newName = "$trackNum - $namingArtist - $namingAlbum$($track.Extension)"

                $newName = $newName -replace '[\\/:*?"<>|]', '_'

                $newPath = Join-Path $finalOutputDir $newName

                if ($track.FullName -ne $newPath) {
                    try {
                        Rename-Item -LiteralPath $track.FullName -NewName $newName -ErrorAction Stop
                        Write-Host "  Renamed: $($track.Name) -> $newName" -ForegroundColor Gray
                        Write-Log "Renamed: $($track.Name) -> $newName"
                    } catch {
                        Write-Host "  Failed to rename: $($track.Name)" -ForegroundColor Yellow
                        Write-Log "WARNING: Failed to rename $($track.Name): $_"
                    }
                }
            }
        }
        Write-Host "Track renaming complete" -ForegroundColor Green
    }
}

# Rename data error tracks with _DATA_ERROR suffix
if ($script:DataErrorTracks.Count -gt 0) {
    Write-Host "`nApplying _DATA_ERROR suffix to skipped tracks..." -ForegroundColor Yellow
    # Re-scan for current files
    $currentFiles = @()
    foreach ($ext in $audioExtensions) {
        $f = Get-ChildItem -LiteralPath $finalOutputDir -Filter $ext -ErrorAction SilentlyContinue
        if ($f) { $currentFiles += $f }
    }

    foreach ($errTrackNum in $script:DataErrorTracks) {
        # Any way a track is named: "1 - A" (cyanrip, under 10 tracks), "01 - A", "2.01 - A", "Book - Disc 2 - 01 - A"
        $matchingFile = $currentFiles | Where-Object {
            $nameParts = Get-TrackNameParts -BaseName $_.BaseName -Book $(if ($Audiobook) { $safeAlbum })
            $nameParts -and $nameParts.Track -eq [int]$errTrackNum -and $_.BaseName -notlike '*_DATA_ERROR'
        } | Select-Object -First 1
        if ($matchingFile) {
            $newName = "$($matchingFile.BaseName)_DATA_ERROR$($matchingFile.Extension)"
            try {
                Rename-Item -LiteralPath $matchingFile.FullName -NewName $newName -ErrorAction Stop
                Write-Host "  $($matchingFile.Name) -> $newName" -ForegroundColor Yellow
                Write-Log "Data error rename: $($matchingFile.Name) -> $newName"
            } catch {
                Write-Host "  Failed to rename: $($matchingFile.Name)" -ForegroundColor Red
                Write-Log "WARNING: Failed to rename data error track $($matchingFile.Name): $_"
            }
        }
    }
}

# Ensure metadata tags are set from input arguments (especially when MusicBrainz unavailable)
# This guarantees ARTIST, ALBUM, ALBUMARTIST, TITLE, TRACKNUMBER are never blank
Write-Host "`nEnsuring metadata tags from disc details..." -ForegroundColor Yellow

# Re-scan for tracks (in case they were renamed)
$rippedTracks = @()
foreach ($ext in $audioExtensions) {
    $files = Get-ChildItem -LiteralPath $finalOutputDir -Filter $ext -ErrorAction SilentlyContinue
    if ($files -and $files.Count -gt 0) {
        $rippedTracks = $files | Sort-Object Name
        $detectedFormat = $ext.TrimStart("*.")
        break
    }
}

if ($rippedTracks.Count -gt 0 -and $detectedFormat -eq "flac") {
    # Check if metaflac is available
    $metaflacAvailable = Get-Command metaflac -ErrorAction SilentlyContinue

    if ($metaflacAvailable) {
        # Use CDDB data for tags when available, otherwise fall back to script params
        $tagArtist = if ($script:CddbResult -and $script:CddbResult.Artist) { $script:CddbResult.Artist } elseif ($artist) { $artist } else { "Unknown Artist" }
        $tagAlbum = if ($script:CddbResult -and $script:CddbResult.Album) { $script:CddbResult.Album } else { $album }
        # The disc's real track count, not the number of files: a partial or resumed
        # rip would otherwise tag tracks as 1/3, 2/3 on a 10-track disc.
        $totalTracks = if ($script:DiscTrackTotal -and $script:DiscTrackTotal -ge $rippedTracks.Count) { $script:DiscTrackTotal } else { $rippedTracks.Count }

        foreach ($track in $rippedTracks) {
            # Extract track number from filename. Without one,
            # leave the tags alone: "1.05 - Title" used to become track 1.
            $nameParts = Get-TrackNameParts -BaseName $track.BaseName -Book $(if ($Audiobook) { $safeAlbum })
            if (-not $nameParts) { continue }
            $trackNum = $nameParts.Track

            # Build track title: CDDB > existing tag > generic "Track ##"
            $trackIdx = $trackNum - 1
            $trackTitle = $null

            # Try CDDB track name first
            if ($script:CddbResult -and $trackIdx -lt $script:CddbResult.Tracks.Count) {
                $trackTitle = $script:CddbResult.Tracks[$trackIdx]
            }

            # Fall back to existing tag
            if (-not $trackTitle) {
                try {
                    $existingTags = & metaflac --show-tag=TITLE $track.FullName 2>$null
                    if ($existingTags -and $existingTags -notmatch "Track\s*\d+|Unknown track") {
                        $trackTitle = ($existingTags -split '=', 2)[1]
                    }
                } catch {}
            }

            # Fall back to generic name
            if (-not $trackTitle) { $trackTitle = "Track $("{0:D2}" -f $trackNum)" }

            # Set all metadata tags
            try {
                # Remove existing tags we're about to set (to avoid duplicates)
                & metaflac --remove-tag=ARTIST --remove-tag=ALBUM --remove-tag=ALBUMARTIST --remove-tag=TITLE --remove-tag=TRACKNUMBER --remove-tag=TRACKTOTAL $track.FullName 2>$null

                # Set new tags
                $discTags = @()
                if ($script:CddbResult -and $script:CddbResult.DiscNumber) {
                    # Sibling-disc match: same album tag and a disc number, so players group the set.
                    & metaflac --remove-tag=DISCNUMBER --remove-tag=RELEASE_ID $track.FullName 2>$null
                    $discTags = @("--set-tag=DISCNUMBER=$($script:CddbResult.DiscNumber)", "--set-tag=RELEASE_ID=$($script:CddbResult.ReleaseId)")
                }
                & metaflac --set-tag="ARTIST=$tagArtist" --set-tag="ALBUM=$tagAlbum" --set-tag="ALBUMARTIST=$tagArtist" --set-tag="TITLE=$trackTitle" --set-tag="TRACKNUMBER=$trackNum" --set-tag="TRACKTOTAL=$totalTracks" @discTags $track.FullName

                # metaflac is an external exe: a non-zero exit does not throw, so the
                # catch below never sees it. Check $LASTEXITCODE or we report success
                # on a failed tag. Same pattern as search-metadata.ps1 (-Reset path).
                if ($LASTEXITCODE -eq 0) {
                    Write-Host "  Tagged: $($track.Name)" -ForegroundColor Gray
                    Write-Log "Tagged: $($track.Name) [Artist=$tagArtist, Album=$tagAlbum, Title=$trackTitle, Track=$trackNum/$totalTracks]"
                } else {
                    Write-Host "  Failed to tag: $($track.Name) (metaflac exit $LASTEXITCODE)" -ForegroundColor Yellow
                    Write-Log "WARNING: Failed to tag $($track.Name): metaflac exited $LASTEXITCODE"
                }
            } catch {
                Write-Host "  Failed to tag: $($track.Name)" -ForegroundColor Yellow
                Write-Log "WARNING: Failed to tag $($track.Name): $_"
            }
        }
        Write-Host "Metadata tagging complete" -ForegroundColor Green
    } else {
        Write-Host "  metaflac not found - skipping metadata tagging" -ForegroundColor Yellow
        Write-Log "WARNING: metaflac not available, skipping metadata tagging"
    }
} elseif ($rippedTracks.Count -gt 0) {
    Write-Host "  Metadata tagging only supported for FLAC format" -ForegroundColor Yellow
    Write-Log "Skipping metadata tagging - format is $detectedFormat (only FLAC supported)"
}

Complete-CurrentStep

# ========== AUDIOBOOK NAMES (-Audiobook) ==========
# "01 - Title" (or cyanrip's "2.01 - Title") -> "Book - Disc 2 - 01 - Title"
if ($Audiobook) {
    Write-Host "`nNaming the files after the book..." -ForegroundColor Yellow
    foreach ($f in @(Get-ChildItem -LiteralPath $finalOutputDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav",".aac") })) {
        $newBase = Get-AudiobookTrackName -BaseName $f.BaseName -Book $safeAlbum -Disc $script:SetDisc
        if (-not $newBase -or $newBase -ceq $f.BaseName) { continue }
        try {
            Rename-Item -LiteralPath $f.FullName -NewName "$newBase$($f.Extension)" -ErrorAction Stop
            Write-Log "Renamed for the book: $($f.Name) -> $newBase$($f.Extension)"
        } catch {
            Write-Host "  Failed to rename $($f.Name): $_" -ForegroundColor Red
            Write-Log "WARNING: Failed to rename $($f.Name) for the book: $_"
        }
    }
    Write-Host "Done." -ForegroundColor Green
}

# Eject disc after successful rip
Write-Host "`nEjecting disc from drive $driveLetter..." -ForegroundColor Yellow
try {
    $driveEject = New-Object -comObject Shell.Application
    $driveEject.Namespace(17).ParseName($driveLetter).InvokeVerb("Eject")
    Write-Host "Disc ejected successfully" -ForegroundColor Green
    Write-Log "Disc ejected from drive $driveLetter"
} catch {
    Write-Host "Could not eject disc automatically" -ForegroundColor Yellow
    Write-Log "WARNING: Could not eject disc: $_"
}

} # end if (-not $script:SkipRip)

# ========== STEP 2: VERIFY OUTPUT ==========
Set-CurrentStep -StepNumber 2
Write-Log "STEP 2/4: Verifying output..."
Write-Host "`n[STEP 2/4] Verifying output..." -ForegroundColor Green
Write-Timestamp "Step 2 started"

# Check for ripped files based on format(s). Zero-byte and corrupt files are treated
# as not ripped -- both indicate a silent cyanrip failure (most often a dropped drive
# connection mid-write) where the output file was created but never validly written.
# Test-TrackIntegrity (the same check the resume-detection and Step 1 post-rip checks
# use) catches a truncated-but-nonzero file that a size-only check would miss.
$formatExtMap = @{ "flac" = "*.flac"; "mp3" = "*.mp3"; "opus" = "*.opus"; "aac" = "*.m4a"; "wav" = "*.wav"; "alac" = "*.m4a" }
$rippedFiles = @()
foreach ($f in $formatList) {
    $ext = $formatExtMap[$f]
    if ($ext) {
        $files = Get-ChildItem -LiteralPath $finalOutputDir -Filter $ext -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 0 -and (Test-TrackIntegrity -FilePath $_.FullName) }
        if ($files) { $rippedFiles += $files }
    }
}

if ($rippedFiles.Count -eq 0) {
    # Try to find any audio files
    $anyAudioFiles = Get-ChildItem -LiteralPath $finalOutputDir -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav") }
    if ($anyAudioFiles -and $anyAudioFiles.Count -gt 0) {
        Write-Host "Found $($anyAudioFiles.Count) audio file(s) (different format than expected)" -ForegroundColor Yellow
        $rippedFiles = $anyAudioFiles
    } else {
        # cyanrip may have created a differently-named directory (e.g. Unicode dash truncation).
        # Look for sibling directories that share the same name prefix and contain audio files.
        $parentDir = Split-Path -Parent $finalOutputDir
        $albumLeaf = Split-Path -Leaf $finalOutputDir
        $siblingDirs = Get-ChildItem -LiteralPath $parentDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.CreationTime -ge $script:RunStarted -and (Test-MisnamedFolder -Name $_.Name -Expected $albumLeaf) }
        $foundInSibling = $false
        foreach ($dir in $siblingDirs) {
            $siblingAudio = Get-ChildItem -LiteralPath $dir.FullName -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav") }
            if ($siblingAudio -and $siblingAudio.Count -gt 0) {
                Write-Host "Found audio files in '$($dir.Name)' instead of '$albumLeaf' (cyanrip directory name mismatch)" -ForegroundColor Yellow
                Write-Host "Moving files to expected directory..." -ForegroundColor Yellow
                # Move contents from cyanrip's directory to the expected directory
                Get-ChildItem -LiteralPath $dir.FullName | Move-Item -Destination $finalOutputDir -Force
                Remove-Item -LiteralPath $dir.FullName -Force -ErrorAction SilentlyContinue
                $rippedFiles = Get-ChildItem -LiteralPath $finalOutputDir -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".flac",".mp3",".opus",".m4a",".wav") }
                $foundInSibling = $true
                break
            }
        }
        if (-not $foundInSibling) {
            Stop-WithError -Step "STEP 2/4: Verify output" -Message "No audio files found in $finalOutputDir"
        }
    }
}

Write-Host "Found $($rippedFiles.Count) audio file(s):" -ForegroundColor Green
$totalSize = 0
foreach ($file in $rippedFiles) {
    $sizeMB = [math]::Round($file.Length / 1MB, 2)
    $totalSize += $file.Length
    Write-Host "  - $($file.Name) ($sizeMB MB)" -ForegroundColor Gray
    Write-Log "  Ripped: $($file.Name) ($sizeMB MB)"
}
$totalSizeMB = [math]::Round($totalSize / 1MB, 2)
Write-Host "Total size: $totalSizeMB MB" -ForegroundColor White
Write-Log "Total size: $totalSizeMB MB"

Complete-CurrentStep
Write-Timestamp "Step 2 complete"
Write-Log "STEP 2/4: Verification complete - $($rippedFiles.Count) file(s)"

# ========== STEP 3: COVER ART ==========
Set-CurrentStep -StepNumber 3
Write-Log "STEP 3/4: Downloading cover art..."
Write-Host "`n[STEP 3/4] Downloading cover art..." -ForegroundColor Green
Write-Timestamp "Step 3 started"

$script:CoverArtDownloaded = $false

if ($NoCoverArt) {
    # -NoCoverArt: no download and no embedding by this script (cyanrip may still save its own)
    Write-Host "  Cover art skipped (-NoCoverArt)" -ForegroundColor Yellow
    Write-Log "Cover art skipped: -NoCoverArt"
    $script:CoverArtSource = "skipped"
} else {
    # Check if cover art already exists (cyanrip may have downloaded it)
    $existingArt = Get-ChildItem -LiteralPath $finalOutputDir -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -in @("Front", "Cover", "Folder") }
    if ($existingArt -and $existingArt.Count -gt 0) {
        Write-Host "  Cover art already exists: $($existingArt[0].Name)" -ForegroundColor Green
        Write-Log "Cover art already exists: $($existingArt[0].Name)"
        $script:CoverArtDownloaded = $true
        $script:CoverArtSource = "cyanrip"
    } else {
        # Try to get release ID from cue file for Cover Art Archive lookup
        $releaseId = $null
        $cueFile = Get-ChildItem -LiteralPath $finalOutputDir -Filter "*.cue" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cueFile) {
            $cueContent = Get-Content -LiteralPath $cueFile.FullName -Raw -ErrorAction SilentlyContinue
            if ($cueContent -match 'REM RELEASE_ID "([^"]+)"') {
                $releaseId = $Matches[1]
                Write-Host "  Found Release ID: $releaseId" -ForegroundColor Gray
            }
        }
        # A rip that ran without MusicBrainz (-N) writes no RELEASE_ID into the cue, but the
        # release is usually known from the disc lookup or .discid (2026-11-24: Neil Diamond
        # Disc 2 got another album's iTunes cover although its release had archive art).
        if (-not $releaseId -and $script:KnownReleaseId) {
            $releaseId = $script:KnownReleaseId
            Write-Host "  Release ID from the disc lookup: $releaseId" -ForegroundColor Gray
        }
        # Searches use the album name without this script's " Disc N" folder suffix
        $artSearchAlbum = Get-ArtSearchAlbum -Album $album

        $artDownloaded = $false

        # Try Cover Art Archive first (if we have a release ID)
        if ($releaseId) {
            Write-Host "  Trying Cover Art Archive..." -ForegroundColor Gray
            try {
                $caaHeaders = @{ "User-Agent" = "RipAudio/1.0 (https://github.com/stephenbeale/ripaudio)" }
                $caaUrl = "https://coverartarchive.org/release/$releaseId"
                $caaResponse = Invoke-RestMethod -Uri $caaUrl -Headers $caaHeaders -TimeoutSec 10

                if ($caaResponse.images -and $caaResponse.images.Count -gt 0) {
                    # Find front cover
                    $frontCover = $caaResponse.images | Where-Object { $_.front -eq $true } | Select-Object -First 1
                    if (-not $frontCover) {
                        $frontCover = $caaResponse.images[0]
                    }

                    $imageUrl = $frontCover.image
                    $extension = if ($imageUrl -match '\.(\w+)$') { $Matches[1] } else { "jpg" }
                    $outputFile = Join-Path $finalOutputDir "Front.$extension"

                    Write-Host "  Downloading from Cover Art Archive..." -ForegroundColor Gray
                    Invoke-WebRequest -Uri $imageUrl -OutFile $outputFile -Headers $caaHeaders -TimeoutSec 30
                    Write-Host "  Downloaded: Front.$extension" -ForegroundColor Green
                    Write-Log "Downloaded cover art from Cover Art Archive: Front.$extension"
                    $artDownloaded = $true
                    $script:CoverArtDownloaded = $true
                    $script:CoverArtSource = "Cover Art Archive"
                }
            } catch {
                Write-Host "  Cover Art Archive: not available" -ForegroundColor Yellow
                Write-Log "Cover Art Archive lookup failed: $_"
            }
        }

        # Fallback 1: Search MusicBrainz by artist+album, then use Cover Art Archive
        if (-not $artDownloaded) {
            Write-Host "  Searching MusicBrainz for release..." -ForegroundColor Gray
            try {
                $mbSearchHeaders = @{
                    "User-Agent" = "RipAudio/1.0 (https://github.com/stephenbeale/ripaudio)"
                    "Accept" = "application/json"
                }
                $mbQuery = if ($artist) { "release:`"$artSearchAlbum`" AND artist:`"$artist`"" } else { "release:`"$artSearchAlbum`"" }
                $mbEncodedQuery = [System.Web.HttpUtility]::UrlEncode($mbQuery)
                $mbSearchUrl = "https://musicbrainz.org/ws/2/release?query=$mbEncodedQuery&limit=1&fmt=json"
                $mbSearchResponse = Invoke-MusicBrainzRequest -Uri $mbSearchUrl

                if ($mbSearchResponse.releases -and $mbSearchResponse.releases.Count -gt 0) {
                    $mbReleaseId = $mbSearchResponse.releases[0].id
                    Write-Host "  Found MusicBrainz release: $mbReleaseId" -ForegroundColor Gray

                    Start-Sleep -Milliseconds 1100  # MusicBrainz rate limit

                    $caaSearchUrl = "https://coverartarchive.org/release/$mbReleaseId"
                    $caaSearchResponse = Invoke-RestMethod -Uri $caaSearchUrl -Headers $mbSearchHeaders -TimeoutSec 10

                    if ($caaSearchResponse.images -and $caaSearchResponse.images.Count -gt 0) {
                        $frontCover = $caaSearchResponse.images | Where-Object { $_.front -eq $true } | Select-Object -First 1
                        if (-not $frontCover) { $frontCover = $caaSearchResponse.images[0] }

                        $imageUrl = $frontCover.image
                        $extension = if ($imageUrl -match '\.(\w+)$') { $Matches[1] } else { "jpg" }
                        $outputFile = Join-Path $finalOutputDir "Front.$extension"

                        Invoke-WebRequest -Uri $imageUrl -OutFile $outputFile -Headers $mbSearchHeaders -TimeoutSec 30
                        if ((Test-Path -LiteralPath $outputFile) -and (Get-Item -LiteralPath $outputFile).Length -gt 1000) {
                            Write-Host "  Downloaded: Front.$extension (from MusicBrainz/CAA search)" -ForegroundColor Green
                            Write-Log "Downloaded cover art from MusicBrainz/CAA search: Front.$extension"
                            $artDownloaded = $true
                            $script:CoverArtDownloaded = $true
                            $script:CoverArtSource = "MusicBrainz/CAA"
                        } else {
                            Remove-Item -LiteralPath $outputFile -ErrorAction SilentlyContinue
                        }
                    }
                }
            } catch {
                Write-Host "  MusicBrainz/CAA search: not available" -ForegroundColor Yellow
                Write-Log "MusicBrainz/CAA search failed: $_"
            }
        }

        # Fallback 2: iTunes Search API (free, no auth, high-quality artwork)
        if (-not $artDownloaded) {
            Write-Host "  Trying iTunes Search API..." -ForegroundColor Gray
            try {
                $itunesQuery = if ($artist) { "$artist $artSearchAlbum" } else { $artSearchAlbum }
                $itunesEncoded = [System.Web.HttpUtility]::UrlEncode($itunesQuery)
                $itunesUrl = "https://itunes.apple.com/search?term=$itunesEncoded&media=music&entity=album&limit=10"
                $itunesResponse = Invoke-RestMethod -Uri $itunesUrl -TimeoutSec 10

                if ($itunesResponse.results -and $itunesResponse.results.Count -gt 0) {
                    # First hit whose album name matches, never just the first hit (that was
                    # "Acoustic Christmas" for The Essential Neil Diamond)
                    $itunesHit = @($itunesResponse.results) | Where-Object { Test-AlbumTitleMatch -Found $_.collectionName -Wanted $artSearchAlbum } | Select-Object -First 1
                    if (-not $itunesHit) { Write-Log "iTunes: no album named like '$artSearchAlbum' in $(@($itunesResponse.results).Count) result(s)" }
                    $artworkUrl = if ($itunesHit) { $itunesHit.artworkUrl100 } else { $null }
                    if ($artworkUrl) {
                        # Replace 100x100 with 600x600 for higher resolution
                        $artworkUrl = $artworkUrl -replace '100x100bb', '600x600bb'

                        $outputFile = Join-Path $finalOutputDir "Front.jpg"
                        Invoke-WebRequest -Uri $artworkUrl -OutFile $outputFile -TimeoutSec 30

                        if ((Test-Path -LiteralPath $outputFile) -and (Get-Item -LiteralPath $outputFile).Length -gt 1000) {
                            Write-Host "  Downloaded: Front.jpg (from iTunes)" -ForegroundColor Green
                            Write-Log "Downloaded cover art from iTunes: Front.jpg"
                            $artDownloaded = $true
                            $script:CoverArtDownloaded = $true
                            $script:CoverArtSource = "iTunes"
                        } else {
                            Remove-Item -LiteralPath $outputFile -ErrorAction SilentlyContinue
                        }
                    }
                }
            } catch {
                Write-Host "  iTunes Search: not available" -ForegroundColor Yellow
                Write-Log "iTunes Search failed: $_"
            }
        }

        # Fallback 3: Deezer API (free, no auth, up to 1000x1000 artwork)
        if (-not $artDownloaded) {
            Write-Host "  Trying Deezer API..." -ForegroundColor Gray
            try {
                $deezerQuery = if ($artist) { "$artist $artSearchAlbum" } else { $artSearchAlbum }
                $deezerEncoded = [System.Web.HttpUtility]::UrlEncode($deezerQuery)
                $deezerUrl = "https://api.deezer.com/search/album?q=$deezerEncoded"
                $deezerResponse = Invoke-RestMethod -Uri $deezerUrl -TimeoutSec 10

                if ($deezerResponse.data -and $deezerResponse.data.Count -gt 0) {
                    # Use cover_big (500x500) or cover_xl (1000x1000) for best quality
                    $deezerHit = @($deezerResponse.data) | Where-Object { Test-AlbumTitleMatch -Found $_.title -Wanted $artSearchAlbum } | Select-Object -First 1
                    if (-not $deezerHit) { Write-Log "Deezer: no album named like '$artSearchAlbum' in $(@($deezerResponse.data).Count) result(s)" }
                    $coverUrl = $null
                    if ($deezerHit) {
                        $coverUrl = $deezerHit.cover_xl
                        if (-not $coverUrl) { $coverUrl = $deezerHit.cover_big }
                        if (-not $coverUrl) { $coverUrl = $deezerHit.cover_medium }
                    }

                    if ($coverUrl) {
                        $outputFile = Join-Path $finalOutputDir "Front.jpg"
                        Invoke-WebRequest -Uri $coverUrl -OutFile $outputFile -TimeoutSec 30

                        if ((Test-Path -LiteralPath $outputFile) -and (Get-Item -LiteralPath $outputFile).Length -gt 1000) {
                            Write-Host "  Downloaded: Front.jpg (from Deezer)" -ForegroundColor Green
                            Write-Log "Downloaded cover art from Deezer: Front.jpg"
                            $artDownloaded = $true
                            $script:CoverArtDownloaded = $true
                            $script:CoverArtSource = "Deezer"
                        } else {
                            Remove-Item -LiteralPath $outputFile -ErrorAction SilentlyContinue
                        }
                    }
                }
            } catch {
                Write-Host "  Deezer: not available" -ForegroundColor Yellow
                Write-Log "Deezer lookup failed: $_"
            }
        }

        if (-not $artDownloaded) {
            Write-Host "  No cover art found from any source (continuing without)" -ForegroundColor Yellow
            Write-Log "No cover art found from any source"
        }
    }

    # Embed cover art into FLAC files if art is present
    $script:CoverArtEmbedded = 0
    $artFile = Get-ChildItem -LiteralPath $finalOutputDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -in @('Front', 'Cover', 'Folder') } |
        Select-Object -First 1
    if ($artFile -and (Get-Command metaflac -ErrorAction SilentlyContinue)) {
        Write-Host "  Embedding cover art into FLAC files..." -ForegroundColor Gray
        $flacFiles = Get-ChildItem -LiteralPath $finalOutputDir -Filter "*.flac" -ErrorAction SilentlyContinue
        foreach ($flac in $flacFiles) {
            try {
                $tempArt = Join-Path $env:TEMP "ripaudio_embed_$([System.IO.Path]::GetRandomFileName())"
                Copy-Item -LiteralPath $artFile.FullName -Destination $tempArt -Force
                $embedOut = & metaflac --remove --block-type=PICTURE --dont-use-padding $flac.FullName 2>&1
                $embedOut = & metaflac "--import-picture-from=$tempArt" $flac.FullName 2>&1
                Remove-Item -LiteralPath $tempArt -Force -ErrorAction SilentlyContinue
                if ($LASTEXITCODE -eq 0) {
                    $script:CoverArtEmbedded++
                } else {
                    Write-Log "  metaflac embed failed for $($flac.Name): $embedOut"
                }
            } catch {
                Write-Log "  Embed error for $($flac.Name): $_"
            }
        }
        if ($script:CoverArtEmbedded -gt 0) {
            Write-Host "  Embedded cover art into $($script:CoverArtEmbedded)/$($flacFiles.Count) file(s)" -ForegroundColor Green
            Write-Log "Embedded cover art into $($script:CoverArtEmbedded)/$($flacFiles.Count) FLAC file(s)"
        } else {
            Write-Host "  Cover art embed failed (metaflac error - run search-metadata.ps1 to embed manually)" -ForegroundColor Yellow
            Write-Log "Cover art embed failed for all tracks"
        }
    } elseif ($artFile -and -not (Get-Command metaflac -ErrorAction SilentlyContinue)) {
        Write-Host "  Cover art file exists but metaflac not installed - run search-metadata.ps1 to embed" -ForegroundColor Yellow
        Write-Log "Cover art embed skipped: metaflac not found"
    }
}

Write-Timestamp "Step 3 complete"
Complete-CurrentStep

# ========== STEP 4: OPEN DIRECTORY ==========
Set-CurrentStep -StepNumber 4
Write-Log "STEP 4/4: Opening directory..."
Write-Host "`n[STEP 4/4] Opening output directory..." -ForegroundColor Green
Write-Timestamp "Step 4 started"
Write-Host "Opening: $finalOutputDir" -ForegroundColor Yellow
Start-Process explorer.exe -ArgumentList "`"$($finalOutputDir.TrimEnd('\'))`""
Write-Timestamp "Step 4 complete"
Complete-CurrentStep

# A clean exit code and a finished pipeline don't mean the rip is actually complete -
# corrupt/zero-byte tracks (caught in Step 1) or skipped/data-error tracks (caught
# during ripping) can both leave real gaps in the output. Reflect that in the banner
# itself rather than only in the FILE SUMMARY further down, so a walk-away rip that
# hit trouble doesn't read as an unqualified success at a glance.
$hasIncompleteTracks = $script:CorruptTracks.Count -gt 0 -or $script:SkippedTracks.Count -gt 0 -or $script:DataErrorTracks.Count -gt 0 -or $script:MissingTracks.Count -gt 0
Write-Host "`n========================================" -ForegroundColor Cyan
if ($script:MissingTracks.Count -gt 0) {
    Write-Host "INCOMPLETE - $($script:MissingTracks.Count) of $($script:DiscTrackTotal) tracks missing, see FILE SUMMARY below" -ForegroundColor Red
} elseif ($hasIncompleteTracks) {
    Write-Host "COMPLETE WITH WARNINGS - see FILE SUMMARY below" -ForegroundColor Yellow
} else {
    Write-Host "COMPLETE!" -ForegroundColor Green
}
Write-Host "========================================" -ForegroundColor Cyan
Write-Timestamp "Session complete"

# Show summary
Write-Host "`nProcessed: $(Get-AlbumSummary)" -ForegroundColor White
Write-Host "Format: $bannerFormat" -ForegroundColor White
Write-Host "Final location: $finalOutputDir" -ForegroundColor White

# Show completed steps
Show-StepsSummary

# File summary
Write-Host "`n--- FILE SUMMARY ---" -ForegroundColor Cyan
Write-Host "  Total tracks: $($rippedFiles.Count)" -ForegroundColor White
Write-Host "  Total size: $totalSizeMB MB" -ForegroundColor White
$mdColor = switch ($script:MetadataSource) { "MusicBrainz" { "Green" } "CDDB" { "Yellow" } default { "Red" } }
Write-Host "  Metadata: $($script:MetadataSource)" -ForegroundColor $mdColor
$coverArtStatus = if ($script:CoverArtDownloaded) { "Yes ($($script:CoverArtSource))" } else { "No" }
Write-Host "  Cover art: $coverArtStatus" -ForegroundColor White
if ($script:CoverArtDownloaded) {
    $totalFlacCount = (Get-ChildItem -LiteralPath $finalOutputDir -Filter "*.flac" -ErrorAction SilentlyContinue).Count
    if ($script:CoverArtEmbedded -gt 0) {
        Write-Host "  Cover art embedded: $($script:CoverArtEmbedded)/$totalFlacCount file(s)" -ForegroundColor $(if ($script:CoverArtEmbedded -ge $totalFlacCount) { "Green" } else { "Yellow" })
    } elseif (Get-Command metaflac -ErrorAction SilentlyContinue) {
        Write-Host "  Cover art embedded: 0/$totalFlacCount file(s) (embed failed)" -ForegroundColor Yellow
    } else {
        Write-Host "  Cover art embedded: not embedded (metaflac not installed)" -ForegroundColor Yellow
    }
}
if ($arResults.DbStatus -eq "found" -and $arResults.TracksVerified -ge 0) {
    Write-Host "  AccurateRip: $($arResults.TracksVerified)/$($arResults.TracksTotal) verified" -ForegroundColor White
} elseif ($arResults.DbStatus -eq "not found") {
    Write-Host "  AccurateRip: disc not in database" -ForegroundColor White
}
# A damaged track is met twice: when its error is reported and when the rip is checked
$script:DataErrorTracks = @($script:DataErrorTracks | Select-Object -Unique)
if ($script:SkippedTracks.Count -gt 0) {
    Write-Host "  Skipped (unreadable): $($script:SkippedTracks.Count) track(s) (tracks $($script:SkippedTracks -join ', '))" -ForegroundColor Red
}
if ($script:DataErrorTracks.Count -gt 0) {
    Write-Host "  Data errors: $($script:DataErrorTracks.Count) track(s) marked _DATA_ERROR (tracks $($script:DataErrorTracks -join ', '))" -ForegroundColor Red
}
if ($script:MissingTracks.Count -gt 0) {
    Write-Host "  Missing: $($script:MissingTracks.Count) of $($script:DiscTrackTotal) track(s) never ripped (tracks $($script:MissingTracks -join ', ')) - re-run this command with the disc still in the drive" -ForegroundColor Red
}
if ($script:CorruptTracks.Count -gt 0) {
    Write-Host "  Corrupt/zero-byte (not usable): $($script:CorruptTracks.Count) file(s) ($($script:CorruptTracks -join ', ')) - re-run this command with the disc still in the drive to resume" -ForegroundColor Red
}
Write-Host "  Log file: $($script:LogFile)" -ForegroundColor White
if ($CheckEbayPrice) {
    $ebayUrl = Get-EbaySoldListingsUrl -Artist $artist -Album $album
    Write-Host "  eBay sold prices (UK, BIN, Very Good+): $ebayUrl" -ForegroundColor White
    Write-Log "eBay sold-listings URL: $ebayUrl"
}
Write-Host "========================================`n" -ForegroundColor Cyan

Show-CoffeeBadge

Write-Log "========== RIP SESSION COMPLETE =========="
Write-Log "Final location: $finalOutputDir"
Write-Log "Total tracks: $($rippedFiles.Count)"
Write-Log "Total size: $totalSizeMB MB"
Write-Log "Metadata source: $($script:MetadataSource)"
if ($script:CoverArtSource) { Write-Log "Cover art source: $($script:CoverArtSource)" }
if ($arResults.TracksVerified -ge 0) {
    Write-Log "AccurateRip: $($arResults.TracksVerified)/$($arResults.TracksTotal) verified"
}
if ($script:SkippedTracks.Count -gt 0) {
    Write-Log "Skipped (unreadable): $($script:SkippedTracks.Count) track(s) (tracks $($script:SkippedTracks -join ', '))"
}
if ($script:DataErrorTracks.Count -gt 0) {
    Write-Log "Data errors: $($script:DataErrorTracks.Count) track(s) marked _DATA_ERROR (tracks $($script:DataErrorTracks -join ', '))"
}
if ($script:MissingTracks.Count -gt 0) {
    Write-Log "Missing: $($script:MissingTracks.Count) of $($script:DiscTrackTotal) track(s) never ripped (tracks $($script:MissingTracks -join ', '))"
}
if ($script:CorruptTracks.Count -gt 0) {
    Write-Log "Corrupt/zero-byte (not usable): $($script:CorruptTracks.Count) file(s) ($($script:CorruptTracks -join ', '))"
}

# If MusicBrainz had no match the tracks will be named "Unknown track".
# Offer to run search-metadata.ps1 to identify and tag them before closing.
if (-not $script:IsProcessingQueue) {
    # Also the generic "NN - Artist - Album" names a rip without MusicBrainz gets
    # (Metadata source: Generic) - those never contain "Unknown track", so before
    # 2026-11-22 a [C]ontinue-without-MusicBrainz rip skipped this offer and went
    # straight to Mp3tag.
    $unknownTracks = @($rippedFiles | Where-Object {
        $_.Name -like "*Unknown track*" -or
        ($script:MetadataSource -eq 'Generic' -and $_.Name -match '^\d{1,2} - .+ - .+\.\w+$')
    })
    if ($unknownTracks.Count -gt 0) {
        Write-Host "`n  Disc not found in MusicBrainz -- $($unknownTracks.Count) track(s) are untagged." -ForegroundColor Yellow
        if ('flac' -notin $formatList) {
            # search-metadata.ps1 is entirely metaflac-based (file scan, tag read/write,
            # cover art embedding all shell out to metaflac) - it cannot see or tag
            # mp3/opus/aac/wav/alac files at all. Launching it here for a non-flac rip
            # used to hard-fail immediately with a confusing "No FLAC files found" error
            # instead of ever reaching the Mp3tag fallback below. Skip the launch entirely
            # for a non-flac output and let the Mp3tag fallback offer to tag it instead.
            Write-Host "  search-metadata.ps1 only supports FLAC tagging and this album was ripped as '$format' - skipping auto-launch." -ForegroundColor Yellow
            Write-Log "Skipped search-metadata.ps1 handoff: ripped format '$format' has no FLAC files for it to tag"
        } else {
            Write-Host "  Run search-metadata.ps1 now to identify and tag this album? [Y/N] (auto-Yes in 30s): " -NoNewline -ForegroundColor White
            $key = $null
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($sw.Elapsed.TotalSeconds -lt 30) {
                try {
                    if ([Console]::KeyAvailable) {
                        $key = [Console]::ReadKey($true)
                        break
                    }
                } catch [System.InvalidOperationException] {
                    # Console input is redirected (e.g. running non-interactively) -
                    # KeyAvailable throws every time in that case. Stop polling immediately
                    # rather than re-throwing on every 200ms tick until the timeout naturally
                    # elapses; the existing null-$key fallback below already auto-Yeses.
                    break
                }
                Start-Sleep -Milliseconds 200
            }
            $sw.Stop()
            $choice = if ($key) { "$($key.KeyChar)".ToUpper() } else { $null }
            if ($null -eq $choice) { Write-Host "Y (auto)" -ForegroundColor Gray; $choice = "Y" }
            else { Write-Host $choice }
            if ($choice -ne "N") {
                Write-Host "  Launching search-metadata.ps1..." -ForegroundColor Cyan
                Write-Log "Launching search-metadata.ps1 for untagged disc: $finalOutputDir"
                $searchScript = Join-Path $PSScriptRoot "search-metadata.ps1"
                # Quote paths: Start-Process joins -ArgumentList on spaces, so an
                # unquoted path with spaces is split into positional parameters.
                Start-Process powershell.exe -ArgumentList @(
                    "-NoProfile", "-ExecutionPolicy", "Bypass",
                    "-File", "`"$($searchScript.TrimEnd('\'))`"",
                    "-Path", "`"$($finalOutputDir.TrimEnd('\'))`""
                ) -Wait -NoNewWindow
            }
        }
    }

    # Drives Mp3tag's own UI to open its "Discogs Artist + Album" Tag Source dialog,
    # pre-filled from the loaded tags, then stops - deliberately does not click "Next >",
    # since the user wants to review/adjust the artist/album before the actual query goes
    # out. Mp3tag has no CLI switch for this (confirmed against the installed version's
    # full command-line changelog history - it only ever covers loading files on startup),
    # so this drives the real GUI via UI Automation + SendKeys instead.
    #
    # Best-effort throughout: any failure here just logs and returns, leaving Mp3tag open
    # for the user to drive manually - exactly the pre-existing behaviour if this function
    # didn't exist at all, so it can only add convenience, never break the fallback.
    #
    # FRAGILE BY NATURE, not oversight: Mp3tag's Tag Sources menu is not exposed via
    # standard Windows accessibility APIs (confirmed live - no MenuBar control, no
    # UIA-visible popup even while genuinely open), so the target item can only be reached
    # by position (4x Down from the top of the menu = 5th item = "Discogs Artist + Album"),
    # not by name. That position was verified against this machine's real, currently
    # installed Mp3tag and its currently configured Tag Sources list - reordering,
    # removing, or adding a Tag Source above it in Tools > Options > Tag Sources will move
    # it, and this will then land on the wrong item. There's no way to detect that
    # mismatch programmatically; if the automation seems to open the wrong search, this is
    # almost certainly why - recheck the position in the live menu and update
    # $mp3tagDiscogsMenuPosition below.
    function Invoke-Mp3tagDiscogsLookup {
        param([int]$TimeoutSeconds = 15)

        $mp3tagDiscogsMenuPosition = 4  # number of Down presses from the top of Tag Sources

        try {
            Add-Type -AssemblyName UIAutomationClient -ErrorAction Stop
            Add-Type -AssemblyName UIAutomationTypes -ErrorAction Stop
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        } catch {
            Write-Log "  Mp3tag automation: could not load UI Automation assemblies - skipping ($_)"
            return
        }

        if (-not ("Win32Mp3tagAuto" -as [type])) {
            Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win32Mp3tagAuto {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
}
"@
        }

        try {
            # Mp3tag is single-instance: launching it can hand the file off to an existing
            # window under a completely different process ID than Start-Process returned,
            # or take a moment to appear either way. Poll for any top-level window whose
            # title starts with "Mp3tag" rather than trusting a specific launched PID.
            $uiaRoot = [System.Windows.Automation.AutomationElement]::RootElement
            $mp3tagWindow = $null
            $waitSw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($waitSw.Elapsed.TotalSeconds -lt $TimeoutSeconds -and -not $mp3tagWindow) {
                $windowCondition = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window)
                $topWindows = $uiaRoot.FindAll([System.Windows.Automation.TreeScope]::Children, $windowCondition)
                foreach ($w in $topWindows) {
                    if ($w.Current.Name -like "Mp3tag*") { $mp3tagWindow = $w; break }
                }
                if (-not $mp3tagWindow) { Start-Sleep -Milliseconds 300 }
            }
            $waitSw.Stop()

            if (-not $mp3tagWindow) {
                Write-Log "  Mp3tag automation: window did not appear within ${TimeoutSeconds}s - skipping"
                return
            }

            $hwnd = [IntPtr]$mp3tagWindow.Current.NativeWindowHandle

            # SetForegroundWindow alone is sometimes blocked by Windows' anti-focus-stealing
            # protection when called from a background process (confirmed live - it failed
            # outright on one attempt). AttachThreadInput to the currently-foreground
            # thread first is the standard documented workaround.
            $fgWnd = [Win32Mp3tagAuto]::GetForegroundWindow()
            $fgThread = [Win32Mp3tagAuto]::GetWindowThreadProcessId($fgWnd, [ref]0)
            $curThread = [Win32Mp3tagAuto]::GetCurrentThreadId()
            [Win32Mp3tagAuto]::AttachThreadInput($curThread, $fgThread, $true) | Out-Null
            [Win32Mp3tagAuto]::ShowWindow($hwnd, 9) | Out-Null  # SW_RESTORE, in case minimized
            [Win32Mp3tagAuto]::SetForegroundWindow($hwnd) | Out-Null
            [Win32Mp3tagAuto]::AttachThreadInput($curThread, $fgThread, $false) | Out-Null
            Start-Sleep -Milliseconds 500

            if ([Win32Mp3tagAuto]::GetForegroundWindow() -ne $hwnd) {
                Write-Log "  Mp3tag automation: could not bring window to foreground - skipping"
                return
            }

            # Select all tracks, open the Tag Sources menu via its Alt+S mnemonic, move down
            # to the target item, select it. Lands on Mp3tag's own "Search by" dialog,
            # pre-filled with Artist/Album from the loaded tags - stops there deliberately.
            [System.Windows.Forms.SendKeys]::SendWait("^a")
            Start-Sleep -Milliseconds 300
            [System.Windows.Forms.SendKeys]::SendWait("%s")
            Start-Sleep -Milliseconds 500
            [System.Windows.Forms.SendKeys]::SendWait(("{DOWN}" * $mp3tagDiscogsMenuPosition))
            Start-Sleep -Milliseconds 200
            [System.Windows.Forms.SendKeys]::SendWait("{ENTER}")

            Write-Log "  Mp3tag automation: opened Discogs Artist + Album search dialog"
        } catch {
            Write-Log "  Mp3tag automation failed (non-fatal, Mp3tag left open for manual use): $_"
        }
    }

    # After search-metadata.ps1 (or if it was skipped), check if tracks are still untagged.
    # If so, offer to open Mp3tag for manual tagging. Checked across whatever format(s)
    # were actually ripped, not just *.flac - a mp3/opus/aac/wav/alac rip never goes
    # through search-metadata.ps1 (it's flac-only, see above) so this is the only
    # untagged-detection that ever runs for those formats.
    $audioExtensions = $formatList | ForEach-Object { $formatExtMap[$_] } | Where-Object { $_ }
    if (-not $audioExtensions) { $audioExtensions = @("*.flac") }
    $stillUntagged = @(foreach ($ext in $audioExtensions) {
        Get-ChildItem -LiteralPath $finalOutputDir -Filter $ext -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'Unknown track|Unknown disc' -or $_.Name -match '^\d{1,2} - .+ - .+\.\w+$' }
    })
    if ($stillUntagged.Count -gt 0) {
        $mp3tagPath = "${env:ProgramFiles}\Mp3tag\Mp3tag.exe"
        if (-not (Test-Path -LiteralPath $mp3tagPath)) {
            $mp3tagPath = "${env:ProgramFiles(x86)}\Mp3tag\Mp3tag.exe"
        }
        if (Test-Path -LiteralPath $mp3tagPath) {
            Write-Host "`n  Tracks still need metadata. Open Mp3tag to tag manually? [Y/n] (auto-Yes in 30s): " -NoNewline -ForegroundColor Yellow
            $mp3Key = $null
            $mp3Sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($mp3Sw.Elapsed.TotalSeconds -lt 30) {
                try {
                    if ([Console]::KeyAvailable) {
                        $mp3Key = [Console]::ReadKey($true)
                        break
                    }
                } catch [System.InvalidOperationException] {
                    # Redirected console input - stop polling immediately instead of
                    # re-throwing every 200ms; existing null-$mp3Key fallback auto-Yeses.
                    break
                }
                Start-Sleep -Milliseconds 200
            }
            $mp3Sw.Stop()
            $mp3Choice = if ($mp3Key) { "$($mp3Key.KeyChar)".ToUpper() } else { $null }
            if ($null -eq $mp3Choice) { Write-Host "Y (auto)" -ForegroundColor Gray; $mp3Choice = "Y" }
            else { Write-Host $mp3Choice }
            if ($mp3Choice -ne "N") {
                Write-Host "  Opening Mp3tag..." -ForegroundColor Cyan
                Write-Log "Opening Mp3tag for manual tagging: $finalOutputDir"
                Start-Process $mp3tagPath -ArgumentList "/fp:`"$finalOutputDir`""
                Write-Host "  Opening Discogs Artist + Album search..." -ForegroundColor Cyan
                Invoke-Mp3tagDiscogsLookup
            }
        } else {
            Write-Host "`n  Tracks still need metadata. Consider opening Mp3tag to tag manually." -ForegroundColor Yellow
            Write-Host "  Mp3tag not found at default location." -ForegroundColor Gray
        }
    }
}

Enable-ConsoleClose
$host.UI.RawUI.WindowTitle = "$windowTitle - DONE"
if ($arResults.DbStatus -eq "found" -and $arResults.TracksVerified -ge 0 -and $arResults.TracksVerified -lt $arResults.TracksTotal) {
    $host.UI.RawUI.WindowTitle += " - AR PARTIAL"
}
if ($script:DataErrorTracks.Count -gt 0) {
    $host.UI.RawUI.WindowTitle += " - DATA ERRORS"
}

} catch {
    # Handle ProcessQueue item failures (thrown by Stop-WithError)
    if ($script:IsProcessingQueue -and $_.Exception.Message -eq "QUEUE_ITEM_FAILED") {
        $itemFailed = $true
    } else {
        throw
    }
}

# ========== QUEUE ENTRY CLEANUP ==========
if ($script:IsProcessingQueue) {
    if ($itemFailed) {
        $queueStats.Failed++
    } else {
        $queueStats.Processed++
    }
    Remove-FromQueue -Entry $currentEntry

    $queueTotal = $queueStats.Processed + $queueStats.Failed + $queueStats.Skipped
    Write-Host "`n--- Queue progress: $($queueStats.Processed) processed, $($queueStats.Skipped) skipped, $($queueStats.Failed) failed ($queueTotal total) ---" -ForegroundColor Magenta
}

} while ($script:IsProcessingQueue)

# ========== QUEUE AGGREGATE SUMMARY ==========
if ($script:IsProcessingQueue) {
    $queueTotal = $queueStats.Processed + $queueStats.Failed + $queueStats.Skipped
    Write-Host "`n========================================" -ForegroundColor Magenta
    Write-Host "QUEUE COMPLETE!" -ForegroundColor Green
    Write-Host "========================================" -ForegroundColor Magenta
    Write-Host "  Albums processed: $($queueStats.Processed)" -ForegroundColor White
    Write-Host "  Albums skipped:   $($queueStats.Skipped)" -ForegroundColor White
    Write-Host "  Albums failed:    $($queueStats.Failed)" -ForegroundColor White
    Write-Host "  Total:            $queueTotal" -ForegroundColor White
    Write-Host "========================================`n" -ForegroundColor Magenta

    # Delete queue file if empty
    $remainingQueue = Read-QueueFile
    if ($remainingQueue.Count -eq 0 -and (Test-Path -LiteralPath $script:QueueFilePath)) {
        Remove-Item -LiteralPath $script:QueueFilePath -Force -ErrorAction SilentlyContinue
    }

    Enable-ConsoleClose
}

} finally {
    # Release the drive claim made after drive selection (runs on exit, errors and Ctrl+C).
    Remove-DriveClaim -DriveLetter $script:ClaimedDrive
}
