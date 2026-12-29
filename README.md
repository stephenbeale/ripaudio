# RipAudio

<img src="assets/logo.svg" alt="RipAudio logo" width="128">

PowerShell script for automated audio CD ripping using cyanrip.

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-support%20RipAudio-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/stephenbeale)

## Overview

This repository contains a PowerShell script for ripping audio CDs to various lossless and lossy formats using cyanrip, with automatic MusicBrainz metadata lookup.

## Features

- **Auto-discovery** of album and artist from disc via MusicBrainz API (no arguments needed)
- **Automated ripping** using cyanrip with MusicBrainz integration
- **4-step processing workflow** with progress tracking (rip, verify, cover art, open)
- **Multiple output formats** (FLAC, MP3, Opus, AAC, WAV, ALAC) with simultaneous encoding
- **Queue mode** for batch ripping multiple discs sequentially
- **CDDB fallback** when MusicBrainz has no match (gnudb.org)
- **Mp3tag fallback** prompts to open Mp3tag for manual tagging when all automated sources fail - automatically selects all tracks and opens Mp3tag's own "Discogs Artist + Album" Tag Source dialog pre-filled with the loaded Artist/Album, ready to review and proceed (Mp3tag has no CLI for this, so it's driven via UI Automation)
- **AccurateRip verification** with per-track reporting
- **Cover art** from 4 sources: Cover Art Archive, MusicBrainz+CAA, iTunes, Deezer
- **Artist/Album organization** with flexible directory structure
- **Path length validation** against Windows MAX_PATH (260 chars)
- **Comprehensive error handling** with recovery guidance
- **Session logging** for debugging and recovery
- **Drive readiness checks** before operations
- **Interactive prompts** for confirmation and conflict resolution
- **Window title management** for tracking concurrent operations
- **Real-time output** from cyanrip (streamed to console during rip, not buffered)
- **Resume interrupted rips** - detects completed tracks and offers to rip only missing ones
- **Automatic disc ejection** after successful rip
- **Console close protection** during rip to prevent accidental closure

## Quick Start

```powershell
# Insert disc and rip — album and artist auto-detected from MusicBrainz
.\rip-audio.ps1

# Override with specific album name
.\rip-audio.ps1 -album "Abbey Road"

# Rip with artist specified
.\rip-audio.ps1 -album "Abbey Road" -artist "The Beatles"

# Rip to MP3 format
.\rip-audio.ps1 -album "Abbey Road" -artist "The Beatles" -format mp3
```

## Requirements

- **Windows OS**
- **cyanrip** installed and available in PATH (install via `winget install cyanrip`)
- **PowerShell 5.1+**

## Installation

### Option A: PowerShell Gallery (recommended)

```powershell
Install-Module RipAudio
```

### Option B: Manual

1. Install cyanrip:
   ```powershell
   winget install cyanrip
   ```

2. Clone or download this repository

3. Run the script from PowerShell

## Usage

```
.\rip-audio.ps1 [-album <string>] [-artist <string>] [-Drive <string>] [-OutputDrive <string>] [-format <string>] [-Quality <int>] [-RequireMusicBrainz] [-Queue] [-ProcessQueue] [-CheckEbayPrice] [-DiscNum <int>] [-Audiobook] [-TotalDiscs <int>] [-OutputFolder <string>]
```

### Parameters

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `-album` | No | - | Album name (auto-detected from disc if omitted) |
| `-artist` | No | - | Artist name (affects output directory structure) |
| `-Drive` | No | auto-detect | CD drive letter (auto-detected if only one optical drive present) |
| `-OutputDrive` | No | prompted | Output drive letter. If omitted, you're prompted interactively (Enter accepts the system drive default); skipped in `-Queue`/`-ProcessQueue`, which keep the silent system-drive default. The chosen drive is validated as ready before ripping starts. |
| `-format` | No | flac | Output format(s), comma-separated (flac, mp3, opus, aac, wav, alac) |
| `-Quality` | No | 0 | Bitrate in kbps for lossy formats (32-320, e.g. 320 for mp3) |
| `-RequireMusicBrainz` | No | - | Stop if disc not found in MusicBrainz (no fallback to generic names) |
| `-Queue` | No | - | Add album to rip queue instead of ripping immediately |
| `-ProcessQueue` | No | - | Process all entries in the rip queue sequentially |
| `-CheckEbayPrice` | No | - | Print a clickable eBay UK sold-listings search URL for the album in the FILE SUMMARY (Buy It Now, Very Good+ condition, UK only, sold listings) |
| `-DiscNum` | No | - | Opt-in multi-disc mode (1-99): rip into ONE shared album folder instead of a separate "Disc N" folder, with track filenames prefixed by disc number so discs don't collide. See "Multi-Disc Albums" below |
| `-Audiobook` | No | - | An audiobook or course: saved as `Audiobooks\<artist>\<album>\Disc N\<album> - Disc N - 01 - <track>`, one folder per disc (`-DiscNum`) |
| `-TotalDiscs` | No | - | How many discs an `-Audiobook` set has; goes in the tags |
| `-OutputFolder` | No | - | Save into this folder instead of `<OutputDrive>\Music` (or `\Audiobooks`) |

### Examples

**Rip a CD with auto-discovery (no arguments needed):**
```powershell
.\rip-audio.ps1
# Queries disc, detects artist/album from MusicBrainz, prompts if multiple releases found
```

**Rip a CD to FLAC (default):**
```powershell
.\rip-audio.ps1 -album "Dark Side of the Moon" -artist "Pink Floyd"
```

**Rip to MP3:**
```powershell
.\rip-audio.ps1 -album "Thriller" -artist "Michael Jackson" -format mp3
```

**Rip to Opus (efficient lossy):**
```powershell
.\rip-audio.ps1 -album "OK Computer" -artist "Radiohead" -format opus
```

**Rip from a different drive:**
```powershell
.\rip-audio.ps1 -album "Kind of Blue" -artist "Miles Davis" -Drive G:
```

**Rip to a different output drive:**
```powershell
.\rip-audio.ps1 -album "Blue Train" -artist "John Coltrane" -OutputDrive F:
```

**Rip compilation/various artists (no artist folder):**
```powershell
.\rip-audio.ps1 -album "Now That's What I Call Music 100"
```

**Rip to MP3 at 320kbps:**
```powershell
.\rip-audio.ps1 -album "Thriller" -artist "Michael Jackson" -format mp3 -Quality 320
```

**Rip to Opus at 128kbps:**
```powershell
.\rip-audio.ps1 -album "OK Computer" -artist "Radiohead" -format opus -Quality 128
```

**Rip to FLAC and MP3 simultaneously:**
```powershell
.\rip-audio.ps1 -album "Rumours" -artist "Fleetwood Mac" -format "flac,mp3"
```

**Rip to FLAC and MP3 at 320kbps simultaneously:**
```powershell
.\rip-audio.ps1 -album "Rumours" -artist "Fleetwood Mac" -format "flac,mp3" -Quality 320
```

**Require MusicBrainz metadata (stop if not found):**
```powershell
.\rip-audio.ps1 -album "Abbey Road" -artist "The Beatles" -RequireMusicBrainz
```

**Check what the physical disc might be worth after ripping:**
```powershell
.\rip-audio.ps1 -album "Connected" -artist "Stereo MC's" -CheckEbayPrice
# FILE SUMMARY includes a clickable eBay UK sold-listings search URL
# (Buy It Now, Very Good+ condition, sold listings only)
```

**Rip a double album, one disc at a time, into separate folders (default):**
```powershell
# With auto-discovery — disc number detected automatically
.\rip-audio.ps1 -Drive G:
# Detects: Led Zeppelin - Mothership Disc 1

# Or override manually:
.\rip-audio.ps1 -album "Mothership Disc 1" -artist "Led Zeppelin" -Drive G:
.\rip-audio.ps1 -album "Mothership Disc 2" -artist "Led Zeppelin" -Drive G:
```

**Rip an audiobook or a course, disc by disc:**
```powershell
.\rip-audio.ps1 -Audiobook -album "Complete French" -artist "Teach Yourself" -DiscNum 1 -TotalDiscs 8 -format mp3
.\rip-audio.ps1 -Audiobook -album "Complete French" -artist "Teach Yourself" -DiscNum 2 -TotalDiscs 8 -format mp3
```

**Rip a double album into ONE shared folder instead, with `-DiscNum`:**
```powershell
.\rip-audio.ps1 -album "The Complete Greatest Hits" -artist "Eagles" -Drive D: -DiscNum 1
# insert disc 2, then:
.\rip-audio.ps1 -album "The Complete Greatest Hits" -artist "Eagles" -Drive H: -DiscNum 2
```
Both discs land in `F:\Music\Eagles\The Complete Greatest Hits\`, with each disc's tracks prefixed by disc number (`1.01 - Take It Easy.flac`, `2.01 - ...`) so disc 2's own track 1 never collides with disc 1's. See "Multi-Disc Albums" below for details.

**Queue multiple albums then rip them all:**
```powershell
# Add albums to the queue
.\rip-audio.ps1 -album "Rumours" -artist "Fleetwood Mac" -Queue
.\rip-audio.ps1 -album "Abbey Road" -artist "The Beatles" -Queue
.\rip-audio.ps1 -album "Kind of Blue" -artist "Miles Davis" -Queue

# Process the queue -- prompts to insert each disc
.\rip-audio.ps1 -ProcessQueue
```

**Queue with specific format and quality:**
```powershell
.\rip-audio.ps1 -album "Thriller" -artist "Michael Jackson" -format mp3 -Quality 320 -Queue
```

## Directory Structure

### With Artist

```
E:\Music\Pink Floyd\Dark Side of the Moon\
    01 - Speak to Me.flac
    02 - Breathe.flac
    03 - On the Run.flac
    ...
```

### Without Artist (compilations, etc.)

```
E:\Music\Now That's What I Call Music 100\
    01 - Track Name.flac
    02 - Another Track.flac
    ...
```

## Processing Steps

The script executes a 4-step workflow:

1. **cyanrip Rip** - Rip audio CD using cyanrip with MusicBrainz lookup
2. **Verify Output** - Check that audio files were created successfully
3. **Cover Art** - Download album cover art (CAA > MusicBrainz+CAA > iTunes > Deezer) and embed into FLAC files
4. **Open Directory** - Open output folder for verification

Each step is tracked, and the system shows completion status and provides recovery guidance if errors occur.

## Queue Mode

Queue mode lets you line up multiple albums for sequential ripping. The queue is stored in `C:\Music\rip-queue.json` with file locking for concurrent safety.

- **`-Queue`** adds an entry (album, artist, format, quality) to the queue file
- **`-ProcessQueue`** reads the queue and processes each entry one at a time
  - Prompts to insert each disc: `Insert disc for [artist - album], press Enter to continue (S to skip, Q to quit)`
  - Press **S** to skip an entry, **Q** to quit the queue
  - Interactive prompts (MusicBrainz unreachable, existing directory, multiple releases) auto-continue in queue mode
  - Shows aggregate summary at the end (processed, failed, skipped counts)

## Auto-Discovery

When `-album` is omitted, the script automatically detects disc metadata before ripping:

1. Reads the disc ID, track count and barcode with `cyanrip -I -N` (no network)
2. Asks MusicBrainz small questions first (disc ID, then barcode) for the album, artist and disc number, then the larger one for track names. If MusicBrainz is too busy for the larger one, the rip still goes ahead with the right album
3. If multiple MusicBrainz releases match, prompts you to select one
4. For multi-disc albums (e.g. "Mothership"), appends `Disc N` to the album name
5. Displays: `Detected: Led Zeppelin - Mothership Disc 1`
6. If discovery fails (stub, API unreachable, no match), prompts for album name manually

Discovery is skipped when:
- `-album` is provided (user override)
- `-ProcessQueue` mode (album/artist come from queue entry)

## Metadata Fallback Chain

When ripping, the script uses multiple sources to ensure track names and metadata:

1. **MusicBrainz** (via cyanrip) - Primary source, automatic lookup by disc ID
2. **CDDB** (gnudb.org) - Fallback when MusicBrainz has no match; uses TOC-based disc ID lookup, then text search
3. **search-metadata.ps1** - Post-rip metadata search across Discogs, MusicBrainz, iTunes, and Deezer APIs
4. **Mp3tag prompt** - When all automated sources fail, prompts to open Mp3tag desktop app for manual tagging; automatically selects all tracks and opens its "Discogs Artist + Album" search dialog pre-filled, ready for you to review and click Next
5. **Generic names** - Last resort: tracks named `01 - Track 01`, `02 - Track 02`, etc.

If a disc is not found in MusicBrainz, the script will:
- Search CDDB by disc ID (computed from the disc's table of contents)
- If that fails, search CDDB by album name
- Show a preview of the CDDB results (artist, album, first 5 tracks) before proceeding
- Run `search-metadata.ps1` for additional API-based search
- If tracks still have generic names, prompt to open Mp3tag (auto-detected from Program Files, 30s auto-Yes timeout)
- Use `-RequireMusicBrainz` to stop instead of falling back

**MusicBrainz connectivity retries back off automatically.** If the pre-rip connectivity check fails (e.g. a `503 Server Unavailable`), choosing `[R]` Retry waits a little longer before each successive attempt (5s, 10s, 15s, capped at 15s) rather than re-hitting the API instantly — a shared public service returning a transient error often needs a moment, and hammering it immediately just resends the request into the same rate-limit or outage window.

## Cover Art Sources

Cover art is downloaded using a sequential fallback chain:

1. **Cover Art Archive** - Direct lookup using release ID from the MusicBrainz cue file
2. **MusicBrainz + CAA** - Search MusicBrainz by artist/album, then fetch from Cover Art Archive
3. **iTunes Search API** - 600x600 artwork
4. **Deezer API** - Up to 1000x1000 artwork

Downloaded art is saved as `Front.jpg` in the album folder and embedded into FLAC files via metaflac.

## AccurateRip Verification

After ripping, the script parses cyanrip's AccurateRip output and reports:

- **Disc-level status**: found, not found, error, mismatch, or disabled
- **Per-track results**: v1/v2 checksums and confidence levels
- **Summary**: "N/M tracks ripped accurately" and "N/M tracks ripped partially accurately"

Results are displayed in green (all verified) or yellow (partial), logged to the session log, and appended to the window title (`- AR PARTIAL` if not all tracks verified).

## Resuming Interrupted Rips

If a rip crashes or is cancelled mid-way, just re-run the **same command** with the disc still in the drive. The script automatically detects the partial work and offers to pick up where it left off — no extra flags needed.

```powershell
# Original rip command (ran, then crashed after track 3)
.\rip-audio.ps1

# Re-run — script detects tracks 1–3 exist, offers to resume from track 4
.\rip-audio.ps1
```

```powershell
# Works the same way when album/artist were specified
.\rip-audio.ps1 -album "Abbey Road" -artist "The Beatles"

# Re-run after a crash
.\rip-audio.ps1 -album "Abbey Road" -artist "The Beatles"
```

**What happens on re-run:**

1. The script checks existing audio files in the output folder against the disc's total track count (from the `.cue` file or `cyanrip -I`)
2. Each existing track is validated (FLAC: `flac --test`, others: file size > 10KB)
3. A summary shows which tracks are valid and which are missing:

```
Valid: 3/12 tracks (1, 2, 3)
Missing: 9 tracks (4, 5, 6, 7, 8, 9, 10, 11, 12)

  [1] Resume (rip tracks 4,5,6,7,8,9,10,11,12 only)
  [2] Re-rip all tracks from scratch
  [3] Abort
```

**Menu options:**
- **Resume** — rip only the missing/invalid tracks (passes `-l` to cyanrip)
- **Re-rip** — discard existing files and rip all tracks from scratch
- **Abort** — cancel without changing anything

**Edge cases:**
- **All tracks valid** — offers to skip the rip entirely or re-rip
- **No valid tracks** — falls back to the standard Continue/Abort menu
- **Can't determine track count** (no cue file, disc query fails) — falls back to Continue/Abort
- **Queue mode** — auto-resumes when missing tracks are detected

### Recovering from a Flaky Drive/USB Connection

If your optical drive is on an unreliable USB port (random disconnects, or disconnects when bumped/when another drive is ejected), a rip can be interrupted mid-track or even mid-TOC-read. The resume feature above handles this — **just re-run the same command with the disc still in the drive** — but a few things are worth knowing about how a dropped connection actually shows up:

- **Detected track count is shown before ripping starts.** If MusicBrainz/CDDB identified the disc, the "Ready to rip" confirmation banner shows `Tracks detected: N`. A suspiciously low count (2 tracks for an album you know has 12) usually means the connection dropped during the initial disc read, not during the rip itself — abort (Ctrl+C) and retry the whole command rather than proceeding, since ripping against a wrong track count won't produce a useful resume point later.
- **A corrupt-but-nonzero file is caught, not just a zero-byte one.** A mid-write disconnect can leave a file with some bytes but an invalid container (fails `flac --test`). This is checked the same way the resume feature validates existing tracks, both right after cyanrip finishes and again in the verify step — a corrupt track is flagged and excluded rather than silently counted as ripped.
- **The final banner reflects trouble even when the exit code doesn't.** cyanrip can exit 0 while still leaving a corrupt track behind (a dropped connection doesn't always make cyanrip itself report failure). If any track was skipped, marked a data error, or found corrupt, the completion banner reads `COMPLETE WITH WARNINGS` instead of `COMPLETE!`, and the affected track(s) are listed in the FILE SUMMARY.
- **A cyanrip crash auto-resumes, not just a stalled track.** A dropped connection can make cyanrip itself die outright (a Windows access violation, exit code `-1073741819`) rather than reporting an error and exiting normally. That now triggers the same auto-resume as an unreadable track: the crashed track is skipped and the remaining ones are ripped, instead of the partial rip being quietly accepted as final.
- **The resume pass re-reads the disc for its track count.** When recovering from a crash or a killed track, the script re-queries the disc live rather than trusting the track total the failed run itself reported — that number can be wrong for exactly the same reason the run failed (a connection dropping mid-TOC-read), which would otherwise make the resume conclude "nothing left to rip" partway through an album. It falls back to the failed run's own figure only if the live re-query returns nothing.
- **No manual file deletion needed to retry.** If cyanrip produces nothing usable at all, the error message points you back to re-running the same command rather than deleting the output folder — the resume path cleans up corrupt/zero-byte files itself.

## continue-rip-audio.ps1

A dedicated resume script for when you'd rather not re-answer `rip-audio.ps1`'s drive/format prompts, or want to jump straight to a specific step (e.g. cover art only, or open the folder). Mirrors the step-based design of the `ripdisc` project's `continue-rip.ps1`, with one difference worth knowing: unlike that script, this one's rip step (step 1) genuinely can be resumed — cyanrip's `-l` flag rips just the missing/invalid track numbers — but it still needs the disc back in the drive to do it.

```powershell
# Interactive — asks which step to resume from
.\continue-rip-audio.ps1 -Album "Welcome to Jamrock" -Artist "Damian Marley"

# Resume ripping missing/corrupt tracks only (disc must be in the drive) - auto-detected
.\continue-rip-audio.ps1 -Album "Destination Anywhere" -Artist "Jon Bon Jovi" -FromStep rip -Drive H

# Skip auto-detection entirely and rip from track 9 through the end - useful when you
# already know exactly where a previous attempt broke (e.g. a crash message naming the
# track) and don't want to trust the file-scan to work it out itself
.\continue-rip-audio.ps1 -Album "Destination Anywhere" -Artist "Jon Bon Jovi" -FromTrack 9 -Drive H

# Tracks are all there — just fetch and embed cover art
.\continue-rip-audio.ps1 -Album "Connected" -Artist "Stereo MC's" -FromStep coverart

# Skip the confirmation prompt (e.g. for unattended re-runs)
.\continue-rip-audio.ps1 -Album "Abbey Road" -Artist "The Beatles" -FromStep verify -Yes
```

**Steps:** `1`/`rip`, `2`/`verify`, `3`/`coverart`, `4`/`open` — same numbering as `rip-audio.ps1`'s own step tracker. Each step's prerequisites are checked before it runs; a mismatch (e.g. asking for `coverart` when no audio files exist yet) suggests the more likely step instead of failing blindly. `-Album` is required so the script can locate the existing output folder — pass the same `-Album`/`-Artist`/`-OutputDrive`/`-format` used for the original `rip-audio.ps1` run.

**`-FromTrack <N>`** — bypasses the automatic missing/invalid-track scan and rips track `N` through the disc's last track directly, trusting you over the file scan. Implies `-FromStep rip` when `-FromStep` is omitted, so `-FromTrack 9` alone is enough — no need to pass both. Tracks `1` to `N-1` are assumed already present and are left untouched (not re-checked, not re-ripped). Meant for exactly the case where you already know where a previous attempt broke — e.g. `rip-audio.ps1`'s own crash message names the failed track directly — and don't want to wait on or trust the automatic scan to rediscover it, especially since the same flaky connection that caused the original failure can also have corrupted the cue file the automatic scan would otherwise read the track count from. The total track count is always re-queried live from the disc (never from a cached cue file) for this reason. If the files expected at tracks `1` to `N-1` aren't actually found (or fail their integrity check), a warning is shown but ripping proceeds anyway — `-FromTrack` is an explicit instruction and wins over the file scan either way. If `-FromStep` is passed explicitly and resolves to anything other than `rip`, `-FromTrack` is ignored (with a note) rather than silently overriding your chosen step.

**Deliberately not carried over from `rip-audio.ps1`** (all of it only matters for *discovering* metadata on a fresh disc, not for continuing an album this script already knows the identity of): multi-release MusicBrainz disambiguation, the CDDB/Discogs fallback chain, generic-name fallback, `-Queue`/`-ProcessQueue`, `-RequireMusicBrainz`, AccurateRip reporting, the `search-metadata.ps1` handoff, and the Mp3tag fallback prompt. Drive selection is also simplified — no live busy-drive scan, just a straightforward "which drive" prompt. If any of these matter for a given album, use `rip-audio.ps1` itself instead.

## MusicBrainz Release Selection

When multiple MusicBrainz releases match a disc, the script prompts you to select the correct one:

```
Select a release:
  1: Tracy Chapman (XE) (1988-04-08)
  2: Tracy Chapman (US) (1988-04-05)
  3: Tracy Chapman (US) (1988)
  4: Tracy Chapman (US) (1988-04-05)
  5: Tracy Chapman (ZA) (1999)

Enter release number (1-5): _
```

This ensures proper track names, album art, and metadata for your specific release (region, pressing date, etc.).

**Double albums:** For multi-disc sets, auto-discovery detects the disc position and appends `Disc N` to the album name automatically (e.g. "Mothership Disc 1", "Mothership Disc 2"). If providing `-album` manually, use different values for each disc to create separate output folders. In queue mode, release 1 is auto-selected.

## Multi-Disc Albums

By default, each disc of a multi-disc set gets its own output folder (`Album Disc 1`, `Album Disc 2`, ...) as described above — that's unchanged and still the default whether the disc number is auto-detected or you pass different `-album` values yourself.

**To rip a whole multi-disc set into ONE shared folder instead**, pass `-DiscNum <n>` when ripping each disc:

```powershell
.\rip-audio.ps1 -album "The Complete Greatest Hits" -artist "Eagles" -Drive D: -DiscNum 1
# swap discs, then:
.\rip-audio.ps1 -album "The Complete Greatest Hits" -artist "Eagles" -Drive H: -DiscNum 2
```

- Both rips use the **same** `-album`/`-artist` (no "Disc N" suffix) and land in one folder: `F:\Music\Eagles\The Complete Greatest Hits\`.
- Every track filename is prefixed with its disc number (`1.01 - Take It Easy.flac`, `2.01 - Hotel California (Live).flac`) so disc 2's own track 1 never collides with disc 1's — cyanrip always numbers a disc's own tracks starting at 1, and without a disc-aware prefix, ripping straight into a shared folder would make the second disc's tracks either fail to write (cyanrip won't overwrite an existing file) or silently overwrite the first disc's.
- The "directory already exists" check and the resume/missing-track detection are both disc-aware under `-DiscNum` — an earlier disc's files sitting in the shared folder are recognised as belonging to another disc and left alone, never treated as stale or as satisfying the current disc's track list.
- Cover art is only fetched/embedded once — if disc 1 already downloaded it, disc 2's rip reuses it rather than searching again.
- **Known gap:** `search-metadata.ps1`'s multi-disc handling still expects one folder = one disc when matching against a MusicBrainz medium, so it does not yet understand a `-DiscNum`-merged shared folder. Don't run it against a merged multi-disc folder yet — tag manually, or wait for that follow-up.
- **Known gap:** the end-of-run "these tracks look untagged, run search-metadata.ps1?" prompt's generic-filename detection doesn't recognise the `N.NN - ` prefix pattern, so it may under-flag a still-generically-named multi-disc rip. `Unknown track`-named files are still caught fine.

## Logging

Session logs are saved to `C:\Music\logs\{artist}_{album}_{timestamp}.log`

Logs include:
- All processing steps
- File operations
- Error messages
- Recovery information

## Error Handling

If an error occurs:
- Window title shows `-ERROR` suffix
- Completed steps are displayed in green
- Remaining steps are listed with manual instructions
- Relevant directory is opened for inspection
- Log file location is provided

### Common rip failure messages

When cyanrip produces no audio at all, the script translates cyanrip's own output into a plain-English reason:

| Message | Likely cause |
|---------|--------------|
| `No disc in drive X: - please insert an audio CD` | Drive is empty |
| `Disc in X: is not an audio CD` | cyanrip recognised a data disc |
| `Drive X: is either busy or doesn't contain an audio CD` | cyanrip printed `Unable to open device!` - another app holds the drive, or the disc is a DVD/data disc (often preceded by cyanrip's bogus `number of minutes (255) truncated to 99` warning). Check the drive listing at the top of the run: an audio CD always shows as `[Audio CD]`, so a real volume label (e.g. `[SILICON VALLEY S2 D2]`) means you've probably picked the wrong drive |
| `Could not access drive X: - verify drive letter is correct` | Drive letter not found |
| `cyanrip could not read the disc TOC ...` | Dirty/damaged disc or a flaky drive connection |

**Silence timeout:** if cyanrip goes completely silent for 5 minutes (no progress, no errors, nothing) - most often a paranoia-level retry loop stuck on a damaged or dirty sector - it's killed automatically and treated the same as a detected read error: the track is skipped, the disc's track count is re-queried live, and the rip resumes on the remaining tracks. This catches stalls the existing consecutive-error counter can't, since that counter only advances on lines matching specific error text and never fires if cyanrip stops producing output entirely.

## Supported Formats

| Format | Extension | Description |
|--------|-----------|-------------|
| `flac` | .flac | Lossless compression (default) |
| `mp3` | .mp3 | Lossy, widely compatible |
| `opus` | .opus | Efficient lossy, good quality/size ratio |
| `aac` | .m4a | Lossy, Apple-compatible |
| `wav` | .wav | Uncompressed lossless |
| `alac` | .m4a | Apple Lossless |

## cyanrip

This script uses [cyanrip](https://github.com/cyanreg/cyanrip), a feature-rich audio CD ripper with:

- Automatic MusicBrainz metadata lookup
- AccurateRip verification
- CDDB support
- Multiple output format support
- Paranoia-based secure ripping

### Key cyanrip Options Used

- `-D` : Output directory
- `-o` : Output format(s)
- `-d` : Drive specification
- `-s` : Drive read offset (default: 0)
- `-b` : Bitrate for lossy formats (kbps)
- `-R` : Release selection index (for multiple MusicBrainz matches)
- `-l` : Track list to rip (comma-separated, used for resume)
- `-I` : Print disc info without ripping (used to detect track count)

## search-metadata.ps1

Standalone script that scans a folder of audio files, searches 4 metadata sources (Discogs, MusicBrainz, iTunes, Deezer), shows a comparison for confirmation, then applies tags, downloads cover art, and renames files.

### Discogs setup (optional, but preferred when present)

Discogs is queried first and preferred over the other sources when it returns a track count that actually matches the local files — this needs a free Personal Access Token:

1. Go to [discogs.com/settings/developers](https://www.discogs.com/settings/developers) and click **Generate new token** (no app registration needed).
2. Set it as a persistent environment variable:
   ```powershell
   [Environment]::SetEnvironmentVariable("DISCOGS_TOKEN", "your-token-here", "User")
   ```
   Also run `$env:DISCOGS_TOKEN = "your-token-here"` in your current terminal so it takes effect immediately without restarting.

Without a token set, Discogs is silently skipped and the script behaves exactly as before (MusicBrainz > Deezer > iTunes) — nothing breaks, you just don't get Discogs results until you set one up.

### Usage

```
.\search-metadata.ps1 -Path <folder> [-Artist <string>] [-Album <string>] [-SkipRename] [-SkipCoverArt] [-Force] [-Recurse] [-DryRun] [-EmbedOnly]
```

### Parameters

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `-Path` | Yes | - | Folder containing audio files (or parent folder with `-Recurse`) |
| `-Artist` | No | - | Artist name hint (auto-detected from tags/folder; ignored with `-Recurse`) |
| `-Album` | No | - | Album name hint (auto-detected from tags/folder; ignored with `-Recurse`) |
| `-SkipRename` | No | - | Don't rename files |
| `-SkipCoverArt` | No | - | Don't download cover art |
| `-Force` | No | - | Skip confirmation prompt (implied with `-Recurse`) |
| `-Recurse` | No | - | Process all subdirectories containing FLAC files |
| `-DryRun` | No | - | Preview all changes without writing to disk |
| `-EmbedOnly` | No | - | Only embed cover art into FLAC files (skip metadata search, tagging, renaming) |

### Examples

```powershell
# Search and apply metadata to a folder
.\search-metadata.ps1 -Path "C:\Music\Unknown Album"

# With artist/album hints
.\search-metadata.ps1 -Path "C:\Music\rip" -Artist "Pink Floyd" -Album "The Wall"

# Skip rename, auto-confirm
.\search-metadata.ps1 -Path "C:\Music\rip" -SkipRename -Force

# Tags only, no artwork or renaming
.\search-metadata.ps1 -Path "C:\Music\rip" -SkipRename -SkipCoverArt

# Process all album folders under a directory
.\search-metadata.ps1 -Path "C:\Music" -Recurse

# Recurse with no renaming
.\search-metadata.ps1 -Path "C:\Music\Pink Floyd" -Recurse -SkipRename

# Preview what would change without writing anything
.\search-metadata.ps1 -Path "C:\Music\Unknown Album" -DryRun

# Dry run across all album folders
.\search-metadata.ps1 -Path "C:\Music" -Recurse -DryRun

# Embed existing cover art into FLAC files (skip metadata search/tagging/renaming)
.\search-metadata.ps1 -Path "C:\Music\Tracy Chapman\Tracy Chapman" -EmbedOnly

# Embed art across entire library
.\search-metadata.ps1 -Path "C:\Music" -Recurse -EmbedOnly

# Dry run — see what would be embedded
.\search-metadata.ps1 -Path "C:\Music\Tracy Chapman\Tracy Chapman" -EmbedOnly -DryRun
```

### 6-Step Workflow (default)

1. **Scan files** - Read existing tags via metaflac, identify gaps
2. **Search metadata** - Query Discogs, MusicBrainz, iTunes, Deezer; merge best results (Discogs > MusicBrainz > Deezer > iTunes, but only when Discogs's track count actually matches the local files - otherwise it's demoted below MusicBrainz to avoid trusting a wrong edition)
3. **Confirm changes** - Show side-by-side comparison, user approves or declines (auto-Yes in 30s)
4. **Apply tags** - Write ARTIST, ALBUM, TITLE, TRACKNUMBER, DATE, GENRE via metaflac
5. **Cover art** - Download best artwork (Discogs > Deezer 1000x1000 > iTunes 600x600 > CAA) and embed into FLAC files
6. **Rename files** - Rename to `## - Title.flac` format

### 2-Step Workflow (`-EmbedOnly`)

1. **Scan files** - Read existing tags, identify FLAC files
2. **Cover art** - Find existing art on disk, or search online and prompt to confirm, then embed into all FLACs

With `-EmbedOnly`, if no art exists on disk the script searches Discogs/MusicBrainz/iTunes/Deezer for artwork. Matching results auto-proceed; mismatches prompt for confirmation (default No). In batch/recurse mode, mismatches are auto-skipped.

### Metadata Source Priority

- **Artist/Album/Date/Tracks**: MusicBrainz > Deezer > iTunes
- **Genre**: Deezer > iTunes
- **Cover art**: Deezer (1000x1000) > iTunes (600x600) > Cover Art Archive
- **Track titles**: MusicBrainz > Deezer

### Artist Mismatch Detection

When search results return a different artist than expected (e.g. searching for a Cher album but iTunes returns Rolling Stones), the script detects the mismatch using fuzzy matching:

- **Batch mode** (`-Recurse`): auto-skips the album (safe default, never applies wrong artist's metadata)
- **Interactive mode**: shows a `WARNING: Artist mismatch` message and prompts `Apply anyway? [y/N]` (default No)
- **No folder artist**: check is skipped (can't compare if the expected artist is unknown)

### Undo Support

All destructive operations are logged with structured `UNDO_*` entries in the session log file, enabling reversal via `undo-metadata.ps1`:

- **UNDO_BASELINE** - original tag values before overwriting (per file)
- **UNDO_RENAME** - original filename before renaming
- **UNDO_COVER_ART** - downloaded cover art file path and whether art pre-existed

## undo-metadata.ps1

Reverses changes made by `search-metadata.ps1` using the structured undo data in its log file.

### Usage

```
.\undo-metadata.ps1 -LogFile <path> [-DryRun]
```

### Parameters

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `-LogFile` | Yes | - | Path to the search-metadata log file (supports wildcards) |
| `-DryRun` | No | - | Preview what would be undone without making changes |

### 4-Step Workflow

1. **Parse log** - scan for `UNDO_BASELINE`, `UNDO_RENAME`, `UNDO_COVER_ART` entries
2. **Preview** - show what will be undone (renames reversed, tags restored, cover art removed)
3. **Confirm** - `Apply undo? [Y/n]` prompt
4. **Execute** - reverse renames first (restore original filenames), then restore original tags, then remove newly downloaded cover art

### Examples

```powershell
# Preview what would be undone (dry run)
.\undo-metadata.ps1 -LogFile "C:\Music\logs\search-metadata_20260224_*.log" -DryRun

# Execute undo
.\undo-metadata.ps1 -LogFile "C:\Music\logs\search-metadata_20260224_143052.log"
```

## audit-metadata.ps1

Scans album folders for missing or incomplete metadata, copies flagged albums to a staging directory, and optionally processes them with `search-metadata.ps1` — all in a single pipeline with continue/exit checkpoints between stages.

### Usage

```
.\audit-metadata.ps1 -Path <folder> [-OutputPath <folder>] [-ReportOnly]
```

### Parameters

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `-Path` | Yes | - | Root music folder to scan (e.g. `C:\Music`) |
| `-OutputPath` | No | `C:\Music\needs-update` | Staging directory for flagged albums |
| `-ReportOnly` | No | - | Print report and write CSV log without copying or processing |

### 4-Step Pipeline

1. **Discover album folders** — find all directories containing FLAC files
2. **Audit metadata** — check each album for missing tags and cover art
3. **Copy flagged albums to staging** — prompted: `N albums flagged. Copy to staging? [Y/n]` (auto-Yes in 30s)
4. **Search & apply metadata** — prompted: `Search & apply metadata to N flagged albums? [Y/n]` (auto-Yes in 30s), then runs `search-metadata.ps1 -Path <staging> -Recurse`

Prompts auto-proceed after 30 seconds with no input. Press `N` at any prompt to stop the pipeline at that point.

With `-ReportOnly`: only steps 1-2 run, a CSV is written, no prompts or processing.

### Checks Performed

1. **Track titles** — flags albums with `Unknown track`, `Track N`, or empty titles
2. **Album-level tags** — flags if Artist, Album, Date, or Genre are missing across all tracks
3. **Cover art** — flags if no `Front.*`, `Cover.*`, or `Folder.*` image exists

### Examples

```powershell
# Report only — see what needs attention without copying or processing
.\audit-metadata.ps1 -Path "C:\Music" -ReportOnly

# Full pipeline — audit, copy, then search & apply metadata
.\audit-metadata.ps1 -Path "C:\Music"

# Copy to a custom staging directory
.\audit-metadata.ps1 -Path "C:\Music" -OutputPath "D:\staging"
```

## Related Projects

- [ripdisc](https://github.com/stephenbeale/ripdisc) - DVD/Blu-ray ripping toolkit using MakeMKV and HandBrake

## Contributing

Contributions are welcome! Please follow the existing code style and patterns.

## Support

RipAudio is free and open source. If it has saved you hours of ripping and tagging, a coffee helps keep it going, and is much appreciated but never expected.

<a href="https://buymeacoffee.com/stephenbeale"><img src="https://img.buymeacoffee.com/button-api/?text=Buy%20me%20a%20coffee&emoji=&slug=stephenbeale&button_colour=FFDD00&font_colour=000000&font_family=Cookie&outline_colour=000000&coffee_colour=ffffff" alt="Buy me a coffee" height="48"></a>

## License

This project is licensed under the [MIT License](LICENSE).

## Notes

- This tool is designed for backing up legally owned physical media
- Ensure you have the legal right to rip any disc you process
- cyanrip must be properly installed and available in PATH
