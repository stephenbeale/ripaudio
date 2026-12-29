# Changelog

All notable changes to this project are documented here.

## 2026-12-29 - Track Names Survive a Busy MusicBrainz

### Added
- `-DiscInfo <file>`: a front end hands over the CD's ID and the names it already found (JSON). They name the
  tracks when MusicBrainz does not answer at rip time, if cyanrip read that same disc.

### Changed
- With `-album` given, the disc's ID is now taken from cyanrip, so its track names can be looked up after the rip.
  Before, a rip started while MusicBrainz was busy kept "Unknown track" names.
- In `-Unattended` mode that look-up waits up to two minutes for a busy MusicBrainz, and takes the first of
  several releases, as the rip itself does.

## 2026-12-29 - A Stuck Drive No Longer Holds a Rip Up

### Changed
- A drive that never starts reading the disc is given 8 minutes, once. It was 20 minutes, twice (The Best of
  The Doors sat for 38 minutes with nothing read). The slowest good disc so far needed 5m23s.
- While a drive is silent, the script says so every 2 minutes and names the limit.
- A disc that hangs on two tracks in a row stops the rip instead of losing 5 minutes on every track. Tracks
  already saved are kept.
- Taking the disc out stops the rip, instead of waiting for the limit.
- The message at the end says which of these happened and what to try.

### Fixed
- Tracks with read errors get `_DATA_ERROR` in their name on discs with fewer than 10 tracks and in audiobooks too.
- Asking the drive what is on the disc had no time limit and could wait for ever (also in `continue-rip-audio.ps1`).
- A rip that saved nothing left empty files behind, and the next try stopped at "already there". They are removed.
- Ripping a disc again to fill in an empty track no longer leaves the empty file beside the new one.

## 2026-12-29 - Each Disc of a Set Has Its Own Folder

### Changed
- `-Disc 2` saves music in `Artist\Album\Disc 2`, as it already did for audiobooks, instead of putting
  every disc in the album's folder as `2.01 - Title`. Albums ripped before are left as they are.
- `search-metadata.ps1` and `get-metadata.ps1` take the album and artist of a `Disc 2` folder from the folders above it.

### Fixed
- A rip that saved nothing could take the files of another album or disc whose folder starts with the same
  10 characters ("Disc 1" and "Disc 10"), believing cyanrip had misnamed its folder. Now only a folder made
  during this rip, with the same name apart from punctuation or cut short, is used, and never for a `Disc N` folder.

## 2026-12-29 - `-DiscNum` Is Now `-Disc`

### Changed
- The disc number is `-Disc`, the same as in rip-disc.ps1. `-DiscNum` still works.

## 2026-12-29 - Audiobooks and Courses, Your Own Folder, a Set's Second Disc

### Added
- **`-Audiobook`**: an audiobook or a course on CD, kept like a TV series. One folder per title and one per disc in the `Audiobooks` library: `F:\Audiobooks\Teach Yourself\Complete French\Disc 2\Complete French - Disc 2 - 01 - Introduction.mp3`. `-album` is the title, `-artist` the author or publisher, `-DiscNum` the disc and `-TotalDiscs` how many there are. Title, author, disc and genre go in the files' tags in every format. Not for the queue yet.
- **`-OutputFolder`**: save into any folder on a drive with a letter, instead of `<drive>\Music` or `<drive>\Audiobooks`.

### Fixed
- **A set's second disc was never ripped with `-DiscNum 2 -Unattended`.** The "directory already exists" menu answered itself with Abort because disc 1's files were there, and the script ended with 0, so a front end showed the disc as finished. With only other discs in the folder there is now no question.
- An abort in `-Unattended` mode ends with 3 and says why, instead of 0.
- With `-Unattended`, a disc that was only partly ripped is resumed (missing tracks only) instead of refused.
- FLAC files named `1.05 - Title` were all tagged as track 1, and ripping disc 2 into a shared folder did the same to disc 1's files.

tests/Test-Audiobooks.ps1 30/30 (Windows PowerShell and pwsh). Whole rips checked with the real cyanrip on made-up disc images; not yet on a real disc.

## 2026-12-16 - End Screen: Flyweight Wording

### Changed
- The Flyweight line on the end screen now reads "Cut, annotate and export videos, ideal for YouTube, Shorts, TikTok" over two rows (it said "YouTube videos"); its link moves down one row. A "|" in a tool one-liner now splits it over two rows. Every end-screen row is still 72 columns (checked in Windows PowerShell and pwsh).

## 2026-12-08 - "Open the Folder" Option When the Album Folder Already Exists

### Added
- **Every "folder already exists" menu has one more option: open the folder.** It opens the album folder in Explorer, then asks the same question again, so the files already there can be looked at before choosing. Covers the "Album folder already exists" (version suffix) menu, "Skip rip? (all tracks present)", the resume menu, "No valid tracks found" and the [1] Continue / [2] Abort menu used when the track count is unknown. New `Read-ExistingFolderChoice`; end of input picks the last real option (Abort) instead of looping. tests/Test-OpenFolderChoice.ps1 14/14 (Windows PowerShell and pwsh).

### Changed
- "[1] Continue (may overwrite existing files)" now says what it does: "deletes the audio files already there, then rips the whole disc".

## 2026-12-08 - Look-Alike Releases Shown Once, Punctuation Made Plain

### Changed
- MusicBrainz releases with the same artist, the same tracks on this disc and the same title once punctuation is plain are one row in the release picker, with the countries joined (`GB, XE`) and the earliest year. When that leaves one row there is no question. Trigger: Rod Stewart "Still the Same... Great Rock Classics of Our Time" was offered twice, GB with `...` and XE with the ellipsis character. The release already written in plain punctuation is used, and cyanrip gets that release's own number (`-R`), not the row number. Releases whose track names are not known are never merged.
- The album name is stored in plain punctuation: the ellipsis character becomes `...`, curly quotes straight ones, en/em dashes hyphens, non-breaking spaces spaces (`ConvertTo-PlainPunctuation`). New `Group-LookalikeReleases`; tests/Test-ReleaseLookalikes.ps1 19/19, Test-SmallLookupsFirst 31/31.

## 2026-12-08 - Release Picker as a Table

### Changed
- **"Multiple releases found" is a bordered table.** It used to be one long line per release (Morrissey, Vauxhall and I: six releases, hard to compare). Values that are the same on every release (artist, album, first and last track) are printed once above the table; #, Country, Year (year only) and Tracks (just the number) are columns, plus Album / track names when they differ and Notes (MusicBrainz disambiguation) when any release has one. Long cells wrap within their column to fit the console. A disc with a single matching release now shows it as a one-row table ("Release found in MusicBrainz:", no # column) before the rip, where it used to be used without showing it (Voodoo Child: The Jimi Hendrix Collection). New `Format-ReleaseTable` and `Split-CellText`; tests/Test-ReleaseTable.ps1 16/16 (Windows PowerShell and pwsh). Not yet seen on a real multi-release disc.

## 2026-12-07 - Small MusicBrainz Lookups First (and the Track-Length Search Joined to Them)

### Fixed
- **A disc MusicBrainz knew took four failed lookups before it was found.** Real case: Chris Rea, God's Great Banana Skin. Discovery started with cyanrip's own lookup, which asks for every release with its track listing. MusicBrainz refuses that large request first when it is busy (503), and the script repeated it four times, with 30 s of waiting, before trying the small disc ID lookup, which worked at once. Discovery now reads the disc with no network (`cyanrip -I -N`), asks the small questions first (disc ID, then barcode), and asks for track names only once the disc is identified. If the track names are refused, the album, artist, disc number and release ID are already known.
- The drive listing made the same large request for every idle audio CD. It now makes one small request per disc, and the main lookup reuses the answer.
- "Multiple releases found" during a rip with `-album` made one large request per release; it now makes one for all of them.
- A disc found while MusicBrainz was busy now keeps its disc number ("Disc 2") and release ID, so the discs of a set no longer share a folder and track names can be looked up after the rip.

### Changed
- `Get-DiscIdentity` replaces `Get-DiscIdentityFallback`. A disc that is not in MusicBrainz is no longer reported as "busy" or asked for again.
- The main disc ID lookup is tried 3 times in all (retries after 2 s and 4 s), and so is the track-length search.
- The track-length search (2026-12-07 entry below) now reads the track positions from the same offline disc read, so it adds no second read of the disc. Order: disc ID, barcode, track lengths, then the album name prompt.
- tests/Test-SmallLookupsFirst.ps1 (Windows PowerShell and pwsh).

## 2026-12-07 - Album Found by Its Track Lengths When the Disc ID Is Unknown

### Added
- **A disc MusicBrainz does not know by its disc ID is now looked up by its track lengths before "Album name (required)" is asked.** Usually it is another pressing of an album MusicBrainz does know: same number of tracks, nearly the same lengths. One request (`discid/-?toc=...&inc=artist-credits+recordings`, no key) brings the albums and their track names. They are shown in a table, best fit first, with how far the worst track is off ("match", or "20s off"). When the first row matches (every track within 3 s), Enter takes it; otherwise Enter means none of these and the album name prompt follows as before. A pick names the album folder and artist, rips with `-N` (cyanrip's own lookup would only fail on this disc ID), names and tags the files from the picked album afterwards, and prints the MusicBrainz link that adds this disc ID to the album. Trigger: The Drifters - Saturday Night At The Movies (disc ID 404, barcode no hits) went straight to the album name prompt; the track-length search had it first, all 10 tracks within 1 s, the other suggestions 20-28 s off.
- tests/Test-TrackLengthSearch.ps1 36/36 (Windows PowerShell and pwsh), with that disc's real cyanrip output and MusicBrainz answer as fixtures.
- **With more than one drive, the next free drive with an audio CD is used without asking** (`Select-AutoAudioDrive`). Busy drives (another rip, or claimed by another window) are skipped and never read; a DVD is passed over. If other free drives also hold an audio CD, their numbers are offered for 10 s ("Ripping D: - type 2 for another audio CD"); Enter or no answer keeps the first. With no audio CD and only one free drive, that drive is used. "Select drive (1-N)" is only asked when none of this settles it. `-Drive` still picks a drive directly.
- tests/Test-AutoDrivePick.ps1 11/11 (Windows PowerShell and pwsh).

### Changed
- **cyanrip's disc lookup is tried 3 times in all, not 4** (retries after 5 s and 10 s; the 15 s one is gone). On a busy MusicBrainz the fourth try never seemed to help, and the smaller lookups and the track-length search still follow. Waiting before them drops from 30 s to 15 s. (Superseded the same day: discovery no longer uses cyanrip's lookup; see the entry above.)

## 2026-12-05 - End Screen: Waffley Removed From the Other-Tools List

### Changed
- The "More free tools by me" section of the end-of-run box (`rip-audio.ps1`, `continue-rip-audio.ps1`, `search-metadata.ps1`, `audit-metadata.ps1` and `undo-metadata.ps1`) no longer lists Waffley. It now shows ripdisc and Flyweight. The box is still 72 columns and every row is the same width in Windows PowerShell 5.1 and pwsh.

## 2026-12-04 - Progress Bar While Ripping

### Added
- **A bar stays at the top of the window while cyanrip runs**, like rip-disc.ps1's MakeMKV bar: whole-disc percentage, elapsed time, time left and the finish time on a 24-hour clock ("will finish at about 18:31"), and the current track. Time left and finish time are worked out once per finished track, not every second, and elapsed shows whole minutes; the bar is only redrawn when its text changes. cyanrip only reports the current track, so the disc figure is worked out from the disc's total time and the length of each finished track. It updates every second, and says so when the drive has sent nothing for 30 seconds. The 10% lines per track are still printed. Same in `continue-rip-audio.ps1`. The time covers the cyanrip run only, not cover art; after an automatic resume it starts again for the remaining tracks.
- tests/Test-RipProgress.ps1 (Windows PowerShell and pwsh).

## 2026-11-27 - A Drive Is Busy the Moment a Rip Picks It

### Fixed
- **A rip started straight after another one could pick the same drive.** A drive only showed as busy once cyanrip was running, which is after the prompts, metadata lookup and countdown, so the user had to wait for one rip to start before starting the next. rip-audio.ps1 now claims the drive as soon as it is picked: `%LOCALAPPDATA%\RipTools\drive-claims\<letter>.claim` (process id, process start time, time, album once known). Other windows list it as `(BUSY - ripaudio in another window since 08:12: <album or starting>)` and refuse it like a running rip. The claim is removed in a top-level finally block (exit, errors, Ctrl+C); a claim whose process has gone, or whose id now belongs to another process, is stale and deleted. ripdisc's music-library offer reads the same files (ripdisc PR). `-Queue` does not claim.
- tests/Test-DriveClaims.ps1 17/17 (Windows PowerShell and pwsh).

## 2026-11-27 - End Screen: Matching Icons, Even Spacing, Coffee at Both Ends

### Changed
- **The end-of-run box (`rip-audio.ps1`, `continue-rip-audio.ps1`, `search-metadata.ps1`, `audit-metadata.ps1` and `undo-metadata.ps1`) now uses one layout for every section.** Each section has a 4-line ASCII icon in a fixed-width left column, text on the right, the link on its own line behind `>>`, and one blank row between sections. Each tool has its own icon (disc for ripdisc, notes for ripaudio, film strip for Flyweight, speech bubble for Waffley), the same height as the coffee cup and the SiteGround building.
- The coffee ask now appears at the bottom as well as the top (shorter, same cup). Wording, links, the "(affiliate)" disclosure and the tool one-liners are unchanged; colours are unchanged.
- The box is 72 columns wide (was 64) and every row is exactly that width in Windows PowerShell 5.1 and pwsh, including the bottom border. Frame rows are now built by one helper instead of a hand-padded line each.
## 2026-11-27 - Disc N of a Set Found From Its Sibling Disc

### Fixed
- **Pure Guitar Moods Discs 2-4 were "not found in MusicBrainz", and Disc 2 was then tagged with a different album of the same name.** MusicBrainz had the 4-disc release, but only Disc 1's disc ID was attached. New `Get-SiblingDiscTitles`: for a `<Album> Disc N` folder whose disc ID is unknown, a sibling `<Album> Disc M` folder's `.discid` RELEASEID gives the release, and medium N's titles are used only when the track count and every track length (within 2 s; `Get-AudioFileSeconds`, metaflac or ffprobe) match. Runs after the existing post-rip title recovery and before any name search. Tags get `DISCNUMBER` and `RELEASE_ID`; the folder's `.discid` gets the RELEASEID.

### Added
- When a disc is matched that way, the end of the rip prints MusicBrainz's attach link (`Get-MusicBrainzAttachUrl`, TOC from cyanrip's log, checked by recomputing the disc ID), so the disc ID can be added to the release for future rips.
- tests/Test-SiblingDisc.ps1 17/17 (Windows PowerShell and pwsh).

## 2026-11-27 - Compilations Without an Album Artist; Square Brackets in Names

### Fixed
- **Pure Guitar Moods Disc 1 ripped into `G:\Music\[unknown]\...` with a wall of "Add-Content: An object at the specified path ... does not exist" errors and "Push-Location: Cannot find path".** cyanrip prints `Album artist: [unknown]` when the MusicBrainz release has no album artist, and that was used as the artist. PowerShell reads `[...]` in `-Path` as a wildcard, so the log file and folder never matched. New `ConvertFrom-CyanripArtist` files `[unknown]` under **Various** (`$script:CompilationArtist`; Disc 2 of the same set was already filed there).
- Every file-system cmdlet in the six scripts now uses `-LiteralPath`, so album and folder names with brackets (e.g. `Pure Guitar Moods [FLAC]`) work in logging, Push-Location, listings, renames, cover art and the metadata tools. Recursive audio listings filter by extension instead of `-Include` (with `-LiteralPath`, Windows PowerShell 5.1 ignores `-Include` and would have counted cover art as stale audio). The three non-recursive cover-art checks used `-Include` without `-Recurse`, which never matched; they now filter by name.

### Changed
- No-match prompt: "Continue without metadata and fix after ripping? (Y/n)", and the follow-up line names search-metadata.ps1 and Mp3tag.
- New tests/Test-BracketPaths.ps1 21/21 (Windows PowerShell and pwsh).

## 2026-11-26 - End Screen: Clearer "More Free Tools" Links

### Changed
- The "More free tools by me" section of the end screen (`Show-CoffeeBadge` in all five scripts) was dim grey and easy to miss. Tool names are now bright green, the one-liners light grey, and each link is on its own line in bright cyan behind a `>>` marker, like the coffee link. No escape codes, so Windows PowerShell 5.1 and pwsh render the same; box width unchanged.
- Descriptions say what each tool does: ripdisc "Rip DVDs and Blu-rays to MP4, titles looked up", Flyweight "Cut, annotate and export YouTube videos", Waffley "Language game: vocab, verbs, typing, speaking" (a vocabulary and verb game, not only colours). Same wording as ripdisc's end screen.

## 2026-11-25 - Album Titles With a Unicode Hyphen: Rip Went Into Another Folder

### Fixed
- **J.Lo - "J to tha L‐O! The Remixes" ripped fine, then stopped with "cyanrip exited with code 0 but produced no audio files".** MusicBrainz spells the title with U+2010 (Unicode hyphen). The folder name kept it, but cyanrip gets its arguments in the Windows ANSI code page, so it received "L-O!" and ripped all 15 tracks into `J to tha L-O! The Remixes`; the check looked in the U+2010 folder, found only `.discid`, and failed before Step 2's look-alike-folder fallback could run. New `ConvertTo-SafeFolderName` (album, artist and version suffix) maps every Unicode dash to "-" and round-trips the name through the ANSI code page with best fit before the existing clean-up, so the folder name is exactly what cyanrip sees. Replaces three inline copies that only knew en and em dashes. New tests/Test-FolderNames.ps1 17/17 (Windows PowerShell and pwsh).

## 2026-11-25 - Logo

### Added
- Logo: a black eighth note on a yellow (#ffd21f) rounded square, the same yellow as the ripdisc and flyweight icons. `assets/logo.svg` (source), `assets/logo.png` (512 px, transparent corners) and `assets/logo.ico` (16, 32, 48, 256 px). Shown at the top of the README.

## 2026-11-24 - Discs With 9 or Fewer Tracks: Every Track Tagged 1, Then Titles Given to the Wrong Files

### Fixed
- **Dire Straits - Brothers in Arms (9 tracks, ripped without MusicBrainz) came out with every title on the wrong file** ("So Far Away", 5:12, was named "07 - The Man's Too Strong"). cyanrip names files `1 - Unknown track.flac` (no leading zero) when a disc has 9 or fewer tracks:
  - rip-audio.ps1 only read two-digit numbers (`'^(\d{2})'`), so every file was tagged track 1/9, "Track 01", the generic-name check missed them, and the post-rip renames skipped them. All six patterns now take one or two digits followed by " - " (a multi-disc `2-01 - Title` is still not read as track 2), new names are zero-padded (`01 - ...`) and files are sorted by number.
  - search-metadata.ps1 sorted the files by TRACKNUMBER even though all nine said 1, so the order was arbitrary. New `Get-TrackOrder`: tags only when every file has one and none repeat, else the file name's leading number (numeric, so 2 before 10), then the name.
- The Brothers in Arms folder was fixed by hand from search-metadata's UNDO lines and the cue (file N = track N): names and TITLE/TRACKNUMBER now match, checked against the track lengths; `flac --test` passes. Musica Surfica (2026-10-29) was tagged the same way but renamed later by another tool; its order follows the cue and was not changed.

### Tests
- New tests/Test-TrackNumbers.ps1 13/13 (the real shuffled Dire Straits order); Test-CoverArtAndPrompts 15/15, Test-MbFallbackLookups 12/12.

## 2026-11-24 - Wrong Cover Art (Another Album's iTunes Hit); Busy-MusicBrainz Prompt Continues After 30 s

### Fixed
- **The Essential Neil Diamond (both discs) got Neil Diamond's "Acoustic Christmas" cover.** Three causes, all fixed in rip-audio.ps1, continue-rip-audio.ps1 and get-metadata.ps1:
  - Cover Art Archive was only asked when the `.cue` had a `RELEASE_ID`, which a rip without MusicBrainz (`-N`) never writes. The release found by the disc lookup (`$script:KnownReleaseId`, or `RELEASEID` in `.discid` for continue-rip-audio.ps1) is now used; Disc 2's release had archive art.
  - Searches included the " Disc 2" folder suffix (`Get-ArtSearchAlbum` drops " Disc N" / " CD N").
  - iTunes and Deezer took the first hit whatever its name (iTunes' first hit for this album is "The Jazz Singer"). They now take the first of up to 10 hits whose album name matches (`Test-AlbumTitleMatch`: words only, bracketed edition notes ignored, equal or containing when 8+ characters), else none.
  - The two existing folders were fixed by hand: Front.jpg and the embedded picture in all 38 FLACs replaced with the Cover Art Archive front (`flac --test` passes).

### Changed
- The busy-MusicBrainz `Choice (C/r/q)` prompts (before the rip and when cyanrip's lookup fails) count down and take Continue after 30 s, so an unattended rip is not left waiting. New `Read-ChoiceWithTimeout` (falls back to Read-Host when input is redirected).

### Tests
- New tests/Test-CoverArtAndPrompts.ps1 16/16 (`-Live` checks iTunes); Test-MbFallbackLookups 12/12.

## 2026-11-24 - Release Picker in One Request; Picked Release's Track Names Kept for a 503 at Rip Time

### Fixed
- **"Fetching track details for each release..." was slow while MusicBrainz was busy.** It made one request per release, each retried 2 s, 4 s, 8 s on 503: about a minute for The Essential Neil Diamond (8 releases), and two releases still showed no details. New `Get-ReleasePickerDetails` makes ONE disc ID request (`discid/<id>?inc=artist-credits+recordings`), which returns every release with its artist, media, disc IDs and tracks in cyanrip's order (checked live: 8 releases in 2 s). Releases that request misses are fetched one by one with a single 2 s retry, stopping at the first refusal; the picker still works without details. `Invoke-MusicBrainzRequest` takes `-RetryDelays`.
- The picker showed the first medium's tracks; it now shows this disc's medium (`Get-ReleaseDiscMedium`: the medium listing the disc ID, else the same track count, else the only one).
- **cyanrip's own lookup could get a 503 at rip time right after a release was picked**, and [C] Continue then gave generic names. The picked release's track names for this disc are now kept (`Get-ReleaseDiscTitles`); the busy prompt says so, and after the `-N` rip the files are named from them (only when the count matches the disc). Metadata source: "MusicBrainz (saved before the rip)".

### Not done
- gnudb (CDDB) now refuses reads without a real email address in `hello=` ("500 Unknown application / developer email"), so the existing post-rip CDDB fallback returns nothing. Not changed: no email is sent (user decision). A barcode lookup via iTunes/Deezer (no key, no email) was measured on 38 logged barcodes: iTunes 20, Deezer 8, iTunes often a deluxe edition.

### Tests
- New `tests/Test-MbFallbackLookups.ps1` (12/12): one request covers all releases, partial cover, busy stop-after-first-failure and retry budgets, disc-2 medium choice.

## 2026-11-22 - search-metadata.ps1 Called Every FLAC Corrupt; Generic Rips Skipped It; -KeepArtist

### Added
- `search-metadata.ps1 -KeepArtist`: keep the album's current artist (its tags/folder, or `-Artist`) instead of the one the search returned, while still taking track titles, album, date, genre and cover from the search. Deezer lists "Tom Jones & Jools Holland" under just "Jools Holland". A per-track artist is still used when it is really that track's own (a featured guest), not the source's album artist repeated. Applied after the artist-mismatch check, so a wrong album is still caught.

### Fixed
- **search-metadata.ps1 rejected every FLAC file as corrupt** ("Skipped 19 corrupt file(s)", then "No FLAC files found"). Its `Test-TrackIntegrity` (added 2026-08-29) still called `metaflac --test`, which is not a metaflac option, so it exited 1 for every file - the same bug PR #147 fixed in rip-audio.ps1. It now uses `flac --test --totally-silent`, like rip-audio.ps1. Found on a good 19-track rip (Tom Jones & Jools Holland; `flac --test` passes); with the fix, a dry run finds all 19 track titles via Deezer while MusicBrainz was returning 503.
- **The artist check called "Tom Jones & Jools Holland" and MusicBrainz's "Tom Jones, Jools Holland" different artists** and skipped the album. `Test-ArtistMismatch` now compares words: `&`, `and`, `+`, `with`, `feat`/`ft`, commas, punctuation and a leading "The" are ignored, and the same words in any order match. 12/12 cases, including real mismatches (Cher vs The Rolling Stones, Dylan Thomas vs Richard Burton, Tom Jones vs Tom Petty) still flagged.
- **A rip continued without MusicBrainz never offered search-metadata.ps1.** Those files are named `NN - Artist - Album.flac` (Metadata source: Generic), but the offer only looked for "Unknown track" in the names, so the run went straight to Mp3tag. Generic-named files now count as untagged too.

## 2026-11-22 - Identify the Disc When MusicBrainz Is Busy; "Fix Names After the Rip" Prompts

### Fixed
- **When MusicBrainz refused cyanrip's lookup, ripaudio could not even read the disc ID and went straight to "Album name (required)".** cyanrip asks for the release with its whole track listing, the request MusicBrainz drops first when overloaded (2026-11-22: every such request got 503 while smaller ones mostly got through), and cyanrip prints the disc ID only after that lookup succeeds. New `Get-DiscIdentityFallback`, run by `Get-DiscMetadata` after cyanrip's retries fail: `cyanrip -I -N` reads the disc ID, track count and barcode (MCN) with no network, then MusicBrainz is asked smaller questions (disc ID with artist names, disc ID alone, barcode search), each retried on 503 by `Invoke-MusicBrainzRequest`. Live on two real discs during the outage: "Tom Jones & Jools Holland" and "Luther Vandross - The Ultimate Luther Vandross" (the second after three 503 retries).
- The pre-rip "MusicBrainz API: OK" check could pass right after discovery had seen cyanrip's lookup fail, so the rip then hit the 503 anyway. When discovery saw that failure, the check now reports MusicBrainz as busy straight away.

### Changed
- Both MusicBrainz-failure prompts (pre-rip check and after cyanrip) now explain that the disc can still be ripped and the names fixed afterwards (CDDB, then search-metadata.ps1, then Mp3tag), and **Enter = Continue** (was Retry): `Show-MusicBrainzBusyHelp`. The manual "Album name" prompt says the name only sets the folder and track names can be fixed after the rip.

## 2026-10-28 - Release Picker Shows the Artist, Release Choice Kept, Auto-Start Countdown

### Fixed
- **The picked release was lost when the follow-up "release details" request timed out.** After the user chose a release, `Get-DiscMetadata` made a second MusicBrainz request for the release details; when that timed out live it returned `$null`, discarding the choice, re-asking for album/artist, and making cyanrip re-prompt for the release after the "No more inputs needed" banner. The per-release fetch now also includes `discids`, and the picked release's response is reused instead of making the second request. The catch now returns the partial result, `ReleaseChoice` is kept even when the album is missing, and an empty manual album entry falls back to the album already found.
- **A single MusicBrainz 503 during disc discovery meant no disc ID and an immediate drop to manual entry.** The discovery `cyanrip -I` now retries after 5s, 10s and 15s when its output contains `MusicBrainz query failed`.

### Changed
- **Release picker shows the artist.** The per-release MusicBrainz fetch now includes `artist-credits`, and a new `Get-ReleaseArtistCredit` helper builds the credit. Both pickers (disc discovery and rip time) show `N: Artist - Title (Country) (Date) | ...`.
- **Discovery hides cyanrip's raw release list:** the MusicBrainz ID lines, `Multiple releases found in database` and the `-R argument` hint are no longer printed (still captured for parsing). The Disc ID line now goes only to the log.
- **Removed the `[ A few more questions to answer... ]` hint** before the final `Press Enter to continue` prompt, since that is the last prompt.
- **The final prompt is now a 20-second auto-start countdown:** Enter starts now, Esc aborts with exit 0 before the log is created, Ctrl+C quits. It falls back to the old blocking `Read-Host` when the red low-track-count warning (2 tracks or fewer) is showing, and starts immediately if console input is redirected.

**Testing status:** the artist display and kept release choice were confirmed on a real disc (Sade "Promise", 4 releases, picked 2, went straight to `Detected: Sade - Promise` with no re-prompt). The discovery retry, output filtering, hint removal and countdown were parse-checked only (0 errors), new lines confirmed ASCII-only, and the discovery filter regex tested against real cyanrip output lines; not run live.

## 2026-10-04 - Crash Resume on Every Path, Honest Completion, MusicBrainz Backoff

Fixes the seven `rip-audio.ps1` bugs found after the Jethro Tull "This Was" crash (cyanrip exit `0xC0000005` in track 3, reported as "Partial rip accepted" / "COMPLETE, Total tracks: 2").

### Fixed
- **Crash auto-resume only covered the first cyanrip launch.** New `Invoke-CyanripWithAutoResume` wraps every launch path (first run, release re-selection, MusicBrainz retry, continue without metadata, CDDB fallback). Resume runs reuse the caller's own arguments (`-N`, `-R`, `-P`, `-b`, ...) with `-l` replaced by the remaining tracks, and a resume of a `-l` list only re-rips tracks from that list.
- **Any non-zero exit with one valid file counted as a finished rip.** After the rip, the track numbers on disk are compared against the disc's real track count (queried live). Missing tracks print a red warning, appear in the FILE SUMMARY, and the banner reads `INCOMPLETE - N of M tracks missing` instead of `COMPLETE!`.
- **Zero-byte files were never flagged as corrupt.** The corrupt-file check now covers every audio file, not just non-empty ones.
- **TRACKTOTAL came from the number of files** (1/3, 2/3 on a 10-track disc). It now uses the disc's track count.
- **Resuming while MusicBrainz was down lost the titles.** `.discid` now keeps an earlier run's `RELEASEID` instead of overwriting it. After a no-MusicBrainz rip, the titles are fetched from that release (or from the disc ID when it maps to exactly one release) and applied through the CDDB rename/tag path. Tracks that already have real titles are no longer renamed to `NN - Artist - Album`, and cyanrip's `Unknown track` is no longer kept as a TITLE tag.
- **MusicBrainz 503s went straight to a prompt.** All API calls go through `Invoke-MusicBrainzRequest`: at least 1.1s between requests, and a 503/429 is retried after 2s, 4s, then 8s. The pre-rip check uses a direct lookup instead of a `release?query=test` search, and any answer below 500 counts as reachable.

### Added
- **Warning before the prompts when the selected drive doesn't hold an audio CD** (label isn't `Audio CD`), with a `Rip anyway? (y/N)` confirm. Not applied in `-Queue`/`-ProcessQueue`. Closes the Roadmap backlog item.

**Testing status:** parse-checked clean, added lines ASCII-only. 17 checks against the extracted functions pass: resume argument building for full-disc and `-l` runs, repeated crashes, ordinary failures not resumed, generic-name detection, 503 retry/backoff timing (mocked), 404 not retried, plus live MusicBrainz calls (health check, and a title lookup for the real "This Was" disc returning 10 tracks). Not run against a real disc. `continue-rip-audio.ps1` is unchanged.

## 2026-10-04 - Fail Fast When cyanrip Is Missing

### Fixed
- **A missing cyanrip only surfaced at STEP 1, after every prompt had been answered, as a raw `CommandNotFoundException`.** Real repro: `.\rip-audio.ps1 -artist "Jethro Tull" -album "Stand Up" -OutputDrive F -Drive G` - `cyanrip.exe` had vanished from its winget package folder at 10:45 (only a renamed `trz*.tmp` copy remained, the pattern an interrupted upgrade/uninstall leaves behind). No code change caused it; the exe was restored by hand.
  - New preflight check right after parameter validation: if `cyanrip` isn't resolvable, print a clear error with the `winget install --id cyanreg.cyanrip --force` fix (plus a hint about the `trz*.tmp` leftover when the package folder exists without the exe) and exit 1 before any prompts. `-Queue` is exempt since it only writes the queue file.

**Testing status:** parse-checked clean, added lines ASCII-only. Preflight exercised for real with cyanrip stripped from PATH (exits 1 with the message, no prompts shown).

## 2026-10-04 - Clearer "Unable to open device" Error

### Fixed
- **cyanrip's `Unable to open device!` fell through to the generic "exited with code 1 and produced no audio files" message.** cyanrip senses the drive but can't open it when another app holds the drive or the disc isn't an audio CD (e.g. a DVD - which also triggers cyanrip's bogus `number of minutes (255) truncated` warning). Now reported as `Drive E: is either busy or doesn't contain an audio CD`.
  - Real repro: `.\rip-audio.ps1 -artist "Jethro Tull" -album "This Was" -OutputDrive F -Drive E` with a DVD (`SILICON VALLEY S2 D2`) in `E:`.

**Testing status:** parse-checked clean, added lines ASCII-only. Not re-run against the drive.

## 2026-09-02 - Non-FLAC Rips Crashed the Untagged-Disc Handoff

### Fixed
- **The post-rip "untagged tracks" handoff launched `search-metadata.ps1` regardless of output format, and `search-metadata.ps1` is FLAC-only.** Whenever a ripped disc had no MusicBrainz match, `rip-audio.ps1` offered (and auto-Yes'd after 30s) a launch of `search-metadata.ps1`. That script is entirely metaflac-based - file scan, tag read/write and cover art embedding all shell out to `metaflac` - so it can only ever see `*.flac` files. Ripping in `mp3` (or `opus`/`aac`/`wav`/`alac`) and hitting an untagged disc therefore hard-failed the handoff immediately with `No FLAC files found in: <path>`, and the run ended there.
  - Real repro: `.\rip-audio.ps1 -artist "Michel Thomas" -album "French Foundation Course CD 2" -Drive D -OutputDrive F -format mp3` - MusicBrainz found no match, `search-metadata.ps1` auto-launched, failed with that exact error, and no fallback was offered.
  - The handoff block now checks `'flac' -notin $formatList` and skips the launch entirely for a non-FLAC rip, with an explanatory console line and log entry instead of a crash.
- **The Mp3tag manual-tagging fallback was also hardcoded to `*.flac`, so skipping the handoff alone would have left non-FLAC rips with no follow-up at all.** The `$stillUntagged` check further down used `-Filter "*.flac"`, meaning a pure-mp3 rip always found zero files and never reached the Mp3tag offer either - the two FLAC assumptions were masking each other, since the crash above meant execution rarely got this far anyway.
  - The extension list is now built from `$formatExtMap` / `$formatList` (the same map already used earlier in the script to build `$rippedFiles`), so the Mp3tag offer fires for whatever format was actually ripped. The generic-filename regex was widened from `\.flac$` to `\.\w+$` to match.
- **`search-metadata.ps1`'s "No FLAC files found" error was confusing when the folder plainly wasn't empty.** Step 1 now checks for other audio files (`*.mp3`, `*.opus`, `*.m4a`, `*.wav`) in the folder and, if any are present, says why: `search-metadata.ps1 only supports FLAC tagging; use Mp3tag or another tool for other formats`.

**Known gap, not addressed here:** `search-metadata.ps1` remains FLAC-only - this change routes non-FLAC rips away from it and into the Mp3tag fallback rather than teaching it other formats. Also unchanged: the generic-filename regex still doesn't recognise the `N.NN - ` prefix from `-DiscNum` shared multi-disc folders (pre-existing, already noted in the `-DiscNum` entry below).

**Testing status:** both files parse-checked clean (`PSParser::Tokenize`, 0 errors), added lines confirmed ASCII-only. **Not hardware-validated** - no real mp3 rip hitting an untagged disc has been run against the fix; the change is reasoned correct against the exact failure sequence in the reported repro.

## 2026-08-29 (still going) - Get-DiscTrackCount's Own MusicBrainz Dependency, and a Stale-File Collision

### Fixed
- **`Get-DiscTrackCount`'s live disc-query fallback depended on MusicBrainz for no reason, and could silently fail on an MB outage.** This function only ever needs the disc's own TOC track count - never metadata - but its `cyanrip -I` query didn't pass `-N`, so on a day with a sustained MusicBrainz outage (this session's recurring 503 issue, tracked in Roadmap.md) the query could fail to ever reach/print `Disc tracks: N` at all. That silently defeated the `-Fresh` fix from earlier today (which was specifically meant to make this live query the reliable source of truth) and fell all the way back to the "could not determine track count" menu - which offers no per-track resume list and proceeds to a blind full re-rip.
  - `-N` added to both the initial query and the multi-release retry, in both `rip-audio.ps1` and `continue-rip-audio.ps1`'s copies of the function.
- **The "could not determine track count" fallback didn't clean up existing files before its full re-rip, so a stale leftover collided with the rename step.** Live incident: an old, mistagged 0.15MB leftover file from an earlier crashed attempt was still sitting in the album folder. This branch's blind re-rip (triggered by the bug above) wrote a genuinely fresh track 1 under a different filename (cyanrip never overwrites an existing name), and the post-rip title-rename step then tried to rename BOTH the stale leftover and the fresh file to the same target name - the stale one won the race, and the fresh, correctly-ripped track 1 was left un-renamed and effectively orphaned. The "may overwrite existing files" wording in this branch's own menu turned out not to be true - cyanrip's write-once behaviour means nothing actually gets overwritten unless something clears the old file first.
  - This branch now removes existing audio files before proceeding, matching the cleanup the "no valid tracks found" branch already did - both branches are choosing a full blind re-rip, so both now start from the same clean slate.

**Not fixed - still needs manual cleanup:** the actual `F:\Music\Eagles\The Complete Greatest Hits CD 2` folder is still in a bad state (track 1 is still the stale 0.15MB file, track 16 is duplicated) - these fixes prevent a repeat, they don't repair what's already on disk.

**Testing status:** both files parse-checked clean, added lines ASCII-only. Not exercised against a real repeat of either failure - both are reasoned correct against the specific sequence found in this incident's log and folder contents.

## 2026-08-29 (yet again) - cyanrip Silence-Timeout Watchdog

### Added
- **New silence-timeout watchdog in `Start-CyanripWithErrorDetection`, ported identically to both `rip-audio.ps1` and `continue-rip-audio.ps1`.** Live incident: the same physical disc produced a fully silent, apparently-hung terminal *twice* in one session - no progress lines, no error text, nothing - most likely a paranoia-level retry loop stuck on a damaged/dirty sector, deep enough that even the 10%-progress-display threshold was never crossed. The existing consecutive-cdio-error counter (kills after 30 error lines in a row) never fires in this scenario, since it requires cyanrip to actually print recognisable error text - a fully silent stall produces nothing for it to count.
  - Tracks wall-clock time since cyanrip last produced *any* output line (progress, error, anything - including lines suppressed from the console by the existing 10%-milestone collapsing). If 5 minutes pass with zero output and the process hasn't exited on its own, it's killed.
  - Deliberately reuses the existing `Killed` result flag rather than inventing a new code path - a silence-timeout kill is handled by exactly the same "skip this track, re-query the disc fresh, resume on the rest" recovery logic already proven for cdio-error kills and cyanrip crashes, at all 8 `Start-CyanripWithErrorDetection` call sites in `rip-audio.ps1` with zero caller-side changes needed. `continue-rip-audio.ps1`'s own (simpler, non-auto-resuming) handling of a killed/nonzero-exit result also needed no changes.
  - 5-minute threshold chosen as generous enough that a genuinely slow-but-working paranoia-level recovery shouldn't false-trigger, while still bounding the wait instead of leaving the user staring at a silent terminal indefinitely.
  - README.md: new "Silence timeout" paragraph under "Error Handling".

**Testing status:** both files parse-checked clean (PowerShell tokenizer, 0 errors), added lines confirmed ASCII-only. **Not exercised against a real silence timeout firing** - the 5-minute threshold has not been observed catching an actual stall live; the mechanism is reasoned correct against the existing, already-proven `Killed`-handling code it plugs into; verifying it fires correctly on the very disc that motivated it is the natural next test.

## 2026-08-29 (later again) - Three Real Bugs From One Bad Rip

Live incident: a single interrupted Eagles disc-2 rip cascaded through three separate,
previously-undiscovered bugs across three scripts, ending with one real track mistagged
as a completely different song from a different album. Traced end to end and fixed at
each stage.

### Fixed
- **`rip-audio.ps1`'s default resume-detection trusted a `.cue` file that a crashed rip
  had corrupted, and declared a 15-tracks-missing album COMPLETE.** A `continue-rip-audio.ps1`
  resume attempt died after 1 track (see below), leaving a `.cue` file behind that only
  reflected the 1 track actually written. The next `rip-audio.ps1` run's resume-detection
  read that `.cue` first (the default, cue-before-live-query shortcut), took its track
  count as gospel, and reported "All 1 tracks already ripped and valid" - marking the
  album finished with 15 of 16 real tracks silently missing.
  - This exact failure class (a crash corrupting a `.cue`'s reported track count) was
    already identified and fixed once today, at two other `Get-DiscTrackCount` call
    sites (PR #145's crash-recovery path, and this session's own `-DiscNum` resume
    path) - but not at this one, the *default* path every ordinary re-run goes through.
  - Fixed by making this call site always pass `-Fresh` (live disc query) instead of
    conditionally. The live query costs a few seconds and needs no interactive input
    even on a multi-release disc; it cannot be corrupted by an earlier failed attempt
    the way a leftover `.cue` file can.
- **`continue-rip-audio.ps1` had no MusicBrainz failure handling at all, so a single MB
  hiccup could kill an entire multi-track resume.** Its cyanrip invocation carried no
  `-N` flag and no connectivity check - cyanrip's own internal MusicBrainz query ran
  unconditionally, and when it hit a `503 Server Unavailable` (this session's ongoing MB
  reliability issue, see the Backlog item in Roadmap.md), cyanrip aborted the whole
  process. A `-FromTrack 1` resume asking for all 16 tracks got exactly 1 before dying.
  - Added a quick, single-attempt, non-interactive MusicBrainz reachability check before
    the cyanrip invocation (unlike `rip-audio.ps1`, this script never prompts to
    retry/skip - a resume should just get on with it). An unreachable API adds `-N` to
    the cyanrip command instead of leaving the query to fail mid-rip and take the whole
    attempt down with it.
- **`search-metadata.ps1` counted every `.flac` file in a folder as a real track, with no
  integrity check**, so leftover corrupt/truncated files from an earlier interrupted rip
  inflated the local track count used for metadata matching. In the incident: 1 genuinely
  valid track plus ~8 corrupt leftovers were counted as "9 FLAC file(s)", and searching
  for a 9-track match against real releases produced nonsense (a 4-track Discogs edition
  explicitly flagged as a different edition, a 25-track Deezer merge, wrong-artist iTunes
  hits) - which is how the one real track ended up retitled "Take It Easy", a song from a
  different disc of the same box set entirely.
  - New `Test-TrackIntegrity` function (same check `rip-audio.ps1`/`continue-rip-audio.ps1`
    already use) now filters `Read-ExistingTags`'s file list before anything downstream
    sees it - corrupt files are reported and skipped, not counted.

**Not fixed in this pass (deliberately out of scope):** the underlying MusicBrainz 503
reliability issue itself (tracked in Roadmap.md's Backlog section, not a client-side bug);
cleanup of already-corrupted folders from before this fix (each one needs to be checked
and likely re-ripped by hand, not auto-repaired); the original cyanrip hang that started
this whole chain (separate issue, discussed but not fixed by user's own choice).

**Testing status:** all three files parse-checked clean (PowerShell tokenizer, 0 errors),
added lines confirmed ASCII-only. None of the three fixes has been exercised against a
real repeat of its triggering scenario - each is reasoned correct against the specific
failure sequence observed in this incident's own pasted transcripts, not independently
reproduced from scratch.

## 2026-08-29 (later still) - Opt-In Shared-Folder Multi-Disc Mode

### Added
- **New `-DiscNum` parameter (1-99)** - opt-in mode to rip a multi-disc set into ONE shared album folder instead of the existing default of a separate "Disc N" folder per disc. Direct user request, live incident: ripping a 2-CD "Eagles - The Complete Greatest Hits" set, MusicBrainz's disc-number detection failed (503 mid-lookup) and the user had to hand-type "The Complete Greatest Hits CD 1" as the album name just to avoid an accidental-overwrite collision on disc 2 - not the folder layout they actually wanted.
  - When `-DiscNum` is passed, the existing auto-detected "Disc N" folder-suffix append is skipped entirely - both discs share the same `-album`/`-artist` output folder.
  - Every track filename gets a disc-number prefix (`NN - Title.ext` -> `N.NN - Title.ext`, e.g. `2.01 - Hotel California.flac`), applied in a new pass right after cyanrip's own rip/rename/tag/eject sequence completes (not interleaved with it), so disc 2's own track 1 never collides with disc 1's already-ripped `1.01 - ...` file.
  - The "directory already exists" check, the resume/missing-track detection, and the stale-file cleanup before a fresh rip are all now disc-aware: under `-DiscNum`, a file belonging to a *different* disc number (or a bare, un-prefixed leftover) is recognised and left alone rather than counted toward the current disc's valid/missing tracks or deleted as stale. Reuses the disc.track (`N.NN`) filename pattern the resume-detection regex already recognised defensively, rather than inventing a second naming convention.
  - Track-count lookup passes the existing `-Fresh` flag (from the earlier crash-recovery fix) whenever `-DiscNum` is set, since a `.cue` file already sitting in the shared folder could belong to a different disc than the one currently in the drive - a live disc query is the only reliable source of truth there.
  - Cover art is unaffected by design - the existing "already exists, skip re-downloading" check in Step 3 means only the first disc actually fetches it; later discs in the same set reuse it.
  - Purely opt-in: omitting `-DiscNum` leaves every existing single-disc and auto-detected multi-disc (separate "Album Disc N" folders) behaviour completely unchanged.
  - README.md: new "Multi-Disc Albums" section, `-DiscNum` parameter row, updated usage synopsis, and a new example.

**Known gaps, documented rather than silently left:**
- `search-metadata.ps1`'s existing multi-disc matching logic still assumes one folder = one disc when comparing local track count against a MusicBrainz medium - it does not yet understand a `-DiscNum`-merged shared folder and should not be run against one yet.
- The end-of-run "these tracks look untagged" prompt's generic-filename detection (`^\d{2} - .+ - .+\.flac$`) doesn't recognise the new `N.NN - ` prefix pattern, so a still-generically-named multi-disc rip may be under-flagged there. The `Unknown track`/`Unknown disc` substring check in the same condition is unaffected and still catches those.

**Testing status:** verified by PowerShell tokenizer parse-check only; added lines confirmed ASCII-only. Not exercised against a real two-disc rip end-to-end - the disc-prefix rename, the disc-aware resume/stale-file filtering, and the `-Fresh` track-count bypass are each individually reasoned to be correct against the existing code they modify, but the full disc-1-then-disc-2 sequence has not been run against real hardware.

## 2026-08-29 (continued)

### Changed
- **MusicBrainz connectivity retries now back off automatically instead of re-hitting the API instantly.** Live pattern this session: the pre-rip connectivity check failed repeatedly with `503 Server Unavailable` across multiple separate rip attempts, and hitting `[R]` Retry sent the exact same request again with no gap - a shared public service returning a transient error (rate limiting or a brief outage) often needs a moment, so an instant re-hit just resends into the same window.
  - Both pre-flight connectivity-check retry loops (`-RequireMusicBrainz` and the normal `[R]/[C]/[Q]` path) now wait before each successive retry: 5s, then 10s, then 15s, capped at 15s. Resets each time the check is entered fresh (a new album/rip).
  - Each retry attempt number is now included in the log line (`MusicBrainz connectivity retry N failed: ...`), so a genuinely sustained outage across many rips is easier to spot after the fact than before, when every failure logged identically.
  - Does not touch the *other*, separate MusicBrainz-retry path (cyanrip itself reporting `MusicBrainz query failed`/`Connection failed` mid-rip, further down in the script) - that path re-invokes cyanrip on retry, a much heavier operation than a lightweight connectivity probe, and wasn't the one hit in the observed failures.

**Testing status:** verified by PowerShell tokenizer parse-check only; added lines confirmed ASCII-only. Not exercised against a real, live MusicBrainz outage - the backoff timing itself has not been observed resolving a real 503 faster than instant retries would have. This does not "fix" MusicBrainz being down; it only stops the client from hammering it while it is.

### Fixed
- **`continue-rip-audio.ps1`'s `-FromTrack <N>` now implies `-FromStep rip`, so it no longer has to be passed alongside a redundant step it already determines.** Prompted directly by user feedback on the `-FromTrack` feature shipped in PR #143: "the from step is a bit confusing, isnt it?" - and it was. `-FromTrack` only ever applies to the rip step (that's why the existing "will be ignored" warning fires when `-FromStep` resolves to anything else), yet every invocation still had to spell out `-FromStep rip -FromTrack 9`, restating something the flag already unambiguously implied.
  - When `-FromTrack` is given and `-FromStep` is omitted, `-FromStep` now defaults to `rip` (with a one-line console note saying so) before step resolution runs. Without this default, omitting `-FromStep` dropped into the interactive step-picker menu rather than just doing the one thing `-FromTrack` asked for.
  - **Explicit still beats implied:** if `-FromStep` *is* passed and resolves to something other than `rip`, behaviour is unchanged - the "will be ignored" warning already shipped in PR #143 still fires, and the chosen step is still honoured. Only the omitted case gains the new default.
  - The no-`-FromTrack` case is untouched: an omitted `-FromStep` with no `-FromTrack` still opens the interactive step picker as before.
  - In-script help text/parameter list, one `Show-Usage` example, and README.md's `-FromTrack` description and usage example all updated to show `-FromTrack 9` on its own rather than `-FromStep rip -FromTrack 9`.

**Testing status:** `Parser::ParseFile` reports 0 errors. The new implication logic plus `Resolve-StepKey` were extracted into a standalone test script and run across 3 cases: `-FromTrack 9` with no `-FromStep` defaults to and resolves `rip`; `-FromTrack 0` with no `-FromStep` leaves `-FromStep` empty (interactive step-picker path preserved); `-FromTrack 9 -FromStep coverart` still resolves `coverart`, explicit winning over implied. All three correct. **Not done:** no real disc run - the same disclosed gap PR #143 already carries, since `continue-rip-audio.ps1` has still never been exercised against a real interrupted rip at any step.

## 2026-08-29

### Changed
- **`rip-audio.ps1` now asks which drive to rip to, and validates it up front, instead of silently defaulting to the system drive.** Previously an omitted `-OutputDrive` printed `Output drive defaulting to: C:` and moved on with no check at all - the first time an unready or disconnected output drive was noticed was deep inside Step 1, *after* the whole disc metadata discovery / multiple-release / MusicBrainz flow had already run and several other interactive questions had already been answered. The drive selection and its readiness check now both happen before any of that.
  - When `-OutputDrive` is omitted in normal interactive use, the script prompts (`Output drive (Enter for default: C:)`) via the existing `Show-QuestionHint`/`Read-Host` pattern used by the script's other prompts. Pressing Enter keeps the previous system-drive default, so the old behaviour is still one keystroke away.
  - **The chosen drive is validated regardless of where it came from** - explicitly passed via `-OutputDrive`, typed at the new prompt, or defaulted. Reuses the existing `Test-DriveReady` helper (the same check Step 1 already runs against the full album path) against the bare drive root, so there's no second, divergent notion of "ready".
  - **Mode-aware failure handling:** interactive mode loops on a not-ready drive, re-prompting for a different one (Ctrl+C to abort) rather than dying. `-Queue`/`-ProcessQueue` fail fast with `exit 1` instead, since the output drive is shared across an entire queue run - continuing would only produce the same failure once per disc.
  - **The prompt itself is skipped in `-Queue`/`-ProcessQueue`**, which keep the old silent system-drive default. `-Queue` only records metadata and doesn't write a rip yet, and `-ProcessQueue` is an unattended batch run - this matches how the script's other interactive prompts are already suppressed in those modes.
  - Prints `Output drive: X: - ready` once resolved, replacing the old silent-default line.
  - README.md's `-OutputDrive` parameter row updated to describe the prompt, the Enter-for-default behaviour, the queue-mode exception, and the readiness validation.

**Testing status:** **verified by PowerShell tokenizer parse-check only.** No disc was ripped, no live rip was run, and a real drive-not-ready condition was never reproduced - so the new prompt, the interactive re-prompt loop, and the `-Queue`/`-ProcessQueue` `exit 1` path have not been exercised against actual hardware. The underlying `Test-DriveReady` helper this relies on is pre-existing and already used elsewhere in Step 1, but its use at this new call site is not yet proven live.

### Fixed
- **`Test-TrackIntegrity` called a metaflac option that does not exist, so every FLAC file was classified as corrupt.** The FLAC branch of the check ran `metaflac --test`, but `metaflac` has no `--test` option at all - it only reads and edits metadata blocks and has no audio-stream decode/verify capability. Verified live against the installed FLAC 1.5.0 (winget `Xiph.FLAC`): the command prints ``unrecognized option `--test` `` plus usage text and exits 1 **unconditionally**, for every file, valid or not. `Test-TrackIntegrity` therefore returned `$false` for every FLAC file it was ever asked about.
  - **Real incident that surfaced it, this session:** a rip of "Welcome to Jamrock" by Damian Marley completed cleanly - cyanrip itself reported `Ripping errors: 0`, all 15 tracks written at correct sizes (24-36 MB each) with correct MusicBrainz track titles, and the files play fine - but the post-rip check ran `Test-TrackIntegrity` over them, got `$false` 15 times, concluded "0 valid tracks", and hard-failed the run with `cyanrip produced 15 corrupt/zero-byte file(s) and nothing valid`. Nothing was actually wrong with the rip.
  - **Blast radius was every integrity decision in the script**, not just that one message: the same function gates existing-directory resume-detection (so a fully-ripped album could never be recognised as already done), the post-cyanrip corrupt/valid classification (PR #141), and the Step 2 verify gate. All three were being fed a constant `$false`.
  - **Fix:** the FLAC branch now runs `flac --test --totally-silent <file>` - the actual FLAC decoder's stream-verification flag, shipped in the same install - and probes for `flac` via `Get-Command` instead of `metaflac`. The non-FLAC / tool-missing fallback (file size > 10 KB) is unchanged.
  - `README.md` (resume feature, flaky-drive recovery) and `Roadmap.md` updated where they documented the old `metaflac --test` check. The 2026-08-29 Added entry below still refers to `metaflac --test` as historical record of what was believed true when PR #141 was written; this entry supersedes it.

**Testing status:** **the CLI behaviour is live-verified against the real installed binaries and real files; the integrated script path is not.** Confirmed the old command fails unconditionally (`unrecognized option`, exit 1) against a real, valid, playable FLAC file. Confirmed `flac --test` passes that same file (exit 0), and - importantly - still **fails** a deliberately truncated copy of it (exit 1, `FLAC__STREAM_DECODER_ERROR_STATUS_LOST_SYNC`), so the replacement genuinely detects corruption rather than always passing. Confirmed `--totally-silent` suppresses the copyright banner, progress output and `ok`/error text while preserving the exit code, which this function needs since it runs silently in a loop over every track. The fixed function was then extracted from the real file and run against all 15 real Damian Marley FLACs on disk (`F:\Music\Damian Marley\Welcome to Jamrock`) - all 15 correctly return `$true`. `Parser::ParseFile` reports 0 errors. **Not done:** no full `rip-audio.ps1` run against a real disc, so the fix has not been observed propagating through existing-directory resume-detection or the Step 2 verify gate in situ.

- **A cyanrip crash now triggers auto-resume, and the resume pass no longer trusts a track count the failed run reported itself.** Prompted by a real incident this session: a rip of "Destination Anywhere" by Jon Bon Jovi died with exit code `-1073741819` (`0xC0000005`, a Windows access violation - a genuine process crash, not an error exit) after track 8, and the 8-track partial was silently accepted as final via the "Partial rip accepted" path.
  - **The resume loop was gated entirely on `$result.Killed`**, a flag set only when the script's own watchdog deliberately kills cyanrip after 30+ consecutive `cdio error` lines. A native crash never sets it, so the existing skip-the-bad-track-and-continue logic never engaged at all. New `Test-CyanripCrashExit` helper (`$ExitCode -le -1000000` - native Windows structured-exception exit codes are always huge negative Int32 values, while normal cyanrip exits are small); the loop condition is now `while ($result.Killed -or (Test-CyanripCrashExit $result.ExitCode))`.
  - **The resume pass determined "how many tracks in total" by regex-parsing `Disc tracks: N` out of the crashed run's own output** - trusting a number that can be corrupted by the very flaky USB/drive connection that caused the failure. This file already documents that exact failure mode elsewhere ("a flaky USB connection dropping mid-TOC-read can make cyanrip see far fewer tracks than the disc actually has, e.g. 2 instead of 13"). In the real incident the disc has roughly 12-14 tracks (confirmed against the actual release, and against tracks 1-8 already retagged on disk with real song titles), but the run self-reported a plausible-looking total of **9** - so even a correctly-triggered resume would have concluded "no more tracks to rip".
  - `Get-DiscTrackCount` gained a `-Fresh` switch that skips its cue-file shortcut (a cue written during the failed rip can carry the same corrupted count) and goes straight to a live `cyanrip -I` disc query. The resume loop now uses `Get-DiscTrackCount -Fresh`, falling back to the old self-reported-output parsing only if the live query returns nothing (e.g. drive transiently not responding).
  - Complements PR #141, which catches a flaky-connection rip *after the fact*; this makes the recovery path actually fire and use a trustworthy total. No overlap in the code either PR touches.

**Testing status:** **verified by `Parser::ParseFile` (0 errors), plus the `Test-CyanripCrashExit` classification logic unit-tested in isolation against 5 cases** (access violation `-1073741819`, clean exit `0`, normal error exit `1`, generic `-1`, stack overflow `-1073741571`) - all classified correctly. **NOT hardware-validated:** no crashed or flaky rip was reproduced end-to-end through the actual resume loop; the real incident that prompted the fix already happened and cannot be safely re-triggered on demand. The next real crash-type exit is the first live exercise of this path.

- **An explicit `-Drive` now lists every detected optical drive, not just the one it matched.** Running e.g. `-Drive G` printed only `Using optical drive:` followed by the single matched drive, so a machine with several optical drives (D:, G:, H:) gave no indication the others existed - no way to notice at a glance that the intended drive was a different one. Every other drive-listing path in the script already showed the full list with a `<--` marker on the selection: the auto-detect multi-drive picker, and both explicit-`-Drive` *error* paths (busy drive, drive not found) sitting directly either side of this branch in the same `if`/`elseif` chain. This success branch was simply the one that never got that treatment when it was written.
  - The branch now loops over `$opticalDrives` calling `Write-DriveListLine` for each, marking the matched letter with `-Selected`, exactly as its two sibling error branches already do. Header changed from `Using optical drive:` (Gray) to `Optical drives detected:` (Cyan) to match those siblings.
  - Restores the convention recorded for PR #130 - every drive-listing path shows letter, model, disc label, busy/free state and a selection marker, matching the shape of sibling project `ripdisc`'s listing.
  - Behaviour change is display-only: no drive selection, validation, busy-check or exit-code logic is touched.

**Testing status:** **verified by `Parser::ParseFile` (0 errors) only.** This repo has no test suite. Not exercised against real hardware - the listing was not re-run on this machine's actual three-drive setup (D:, G:, H:), so the rendered multi-drive output for the explicit-`-Drive` success path has not been observed live.

- **`rip-audio.ps1`'s MusicBrainz connectivity check now surfaces the real exception instead of guessing.** All three `catch` blocks in the `Checking MusicBrainz API connectivity...` section discarded `$_` entirely and printed only a generic `(API may be down, rate-limited, or blocked)` hint, with nothing written to the session log either - so a timeout, a TLS handshake failure, a proxy/firewall block, and a genuine HTTP 503 rate-limit were all indistinguishable from each other, both on screen and after the fact in the log. Each now prints `Reason: <exception message>` and writes a matching `Write-Log` line.
  - Covers the initial connectivity probe, the `-RequireMusicBrainz` retry loop (`[R]`/`[Q]`), and the normal retry loop (`[R]`/`[C]`/`[Q]`).
  - Diagnostics only - no control flow, prompt wording, or fallback behaviour (CDDB, generic track names) changes. The existing generic hint line is kept and the real reason is added beneath it.
  - **Note:** the first two of these three `catch` blocks were inadvertently included in the output-drive commit above (PR #138) without being described in its commit message or changelog entry; this entry documents all three together, and PR #139 carries the remaining one.

**Testing status:** **verified by `Parser::ParseFile` (0 errors) only.** This repo has no test suite. The failure path was reproduced manually beforehand to confirm the old `catch` blocks yielded no diagnostic information, but a real MusicBrainz outage/timeout/TLS failure was not forced against the new code, so the exact rendered `Reason:` text has not been observed live.

### Added
- **`rip-audio.ps1` now catches rips a flaky drive/USB connection silently corrupted, instead of reporting `COMPLETE!` regardless.** Prompted by two real interrupted rips pasted by the user this session - a Damian Marley disc whose TOC was misread as 2 tracks instead of 13 (with the second of those also corrupt), and a Jon Bon Jovi disc that failed mid-track-1 - both of which slipped past the existing zero-byte guard and produced a clean-looking summary that didn't reflect what was actually on disk.
  - **Detected track count is now shown before ripping starts** (`Tracks detected: N` in the "Ready to rip" confirmation banner), read from cyanrip's own disc TOC and independent of whether MusicBrainz/CDDB identified the album. A count of 2 or fewer is flagged so a user who knows the album can catch a garbled TOC read (the disconnect-during-discovery failure shape) before walking away, instead of only discovering it after the whole pipeline has already run.
  - **Post-rip validation now checks file integrity, not just size.** The Step 1 post-cyanrip check and Step 2's verify-output check both previously accepted any nonzero-size file as "ripped" - a mid-write disconnect can leave a nonzero-size file that still isn't valid audio (fails `metaflac --test`). Both now reuse the same `Test-TrackIntegrity` check the resume-detection path already trusted, closing the gap that let a corrupt track sail through renaming and tagging into a false "COMPLETE!".
  - **A corrupt track is now flagged even when cyanrip's own exit code is 0** - a dropped USB connection doesn't always make cyanrip itself report failure, so this check runs unconditionally after the rip rather than only inside the existing non-zero-exit-code warning branch.
  - **The completion banner now reads `COMPLETE WITH WARNINGS` instead of `COMPLETE!`** whenever any track was corrupt, skipped, or marked a data error - previously the banner was unconditionally green regardless of what the FILE SUMMARY below it reported. New `Corrupt/zero-byte` line added to the FILE SUMMARY and the session log, matching the existing `Skipped`/`Data errors` lines.
  - Fixed a latent reset bug found while wiring the banner gate: `$script:SkippedTracks` and `$script:DataErrorTracks` were never reset when a queue item hit the "all tracks already valid, skip rip" path, so a `-ProcessQueue` run could carry one album's stale warning counts into the next, clean album's summary.
  - The "nothing usable ripped" error message no longer tells the user to manually delete the output folder - it now points back at the existing resume feature (see README "Resuming Interrupted Rips"), which already cleans up corrupt/zero-byte files itself on re-run.
  - README.md: new "Recovering from a Flaky Drive/USB Connection" section under "Resuming Interrupted Rips".

**Testing status:** **verified by PowerShell tokenizer parse-check only.** No disc was ripped and no real USB disconnect was reproduced against this code - the track-count banner, the integrity-based post-rip/verify checks, the exit-code-independent corrupt warning, and the `COMPLETE WITH WARNINGS` gating have not been exercised live. The failure shapes this targets are real (taken directly from the user's pasted output), but the fix itself is unvalidated against a live repeat of either.

### Added (2)
- **New `continue-rip-audio.ps1` script - a dedicated, step-based way to resume an interrupted `rip-audio.ps1` run**, mirroring the `ripdisc` project's `continue-rip.ps1` pattern. Requested directly by the user as a follow-up to the flaky-drive/USB work above.
  - Four steps, same numbering as `rip-audio.ps1`'s own tracker: `1`/`rip`, `2`/`verify`, `3`/`coverart`, `4`/`open`. `-FromStep` picks where to start (number or name); omit it for an interactive menu.
  - **Unlike `ripdisc`'s continue script, this one's rip step can genuinely be resumed** - cyanrip's `-l` flag rips just the missing/invalid track numbers - but it still needs the disc back in the drive, since `ripdisc`'s Step 1 (MakeMKV) and this project's Step 1 (cyanrip) aren't equivalent: only `ripdisc`'s is fully disc-independent once past Step 1.
  - Per-step prerequisite checks (e.g. asking for `coverart` with no audio files yet suggests `rip` instead) and a retry-hint suggestion on failure (`.\continue-rip-audio.ps1 -Album ... -FromStep N`), same shape as `ripdisc`'s equivalents.
  - Reuses `rip-audio.ps1`'s helpers largely verbatim to minimize drift: `Test-TrackIntegrity`, `Get-DiscTrackCount`, `Test-DriveReady`, `Start-CyanripWithErrorDetection`, the full cover-art source chain (Cover Art Archive -> MusicBrainz/CAA -> iTunes -> Deezer), and the output-drive prompt-then-validate pattern from earlier in this same date's entries.
  - **Deliberately not ported** - documented in the script header and README, not a silent gap: multi-release MusicBrainz disambiguation, CDDB/Discogs fallback, generic-name fallback, `-Queue`/`-ProcessQueue`, `-RequireMusicBrainz`, AccurateRip reporting, the `search-metadata.ps1` handoff, the Mp3tag fallback prompt, and `rip-audio.ps1`'s live busy-drive process scan (this script does a single-check drive validation instead). None of these matter for continuing an album whose identity this script already knows from its existing output folder.
  - README.md: new `continue-rip-audio.ps1` section with usage examples and the same scope caveats.

**Testing status:** **verified by PowerShell tokenizer parse-check only**, plus a manual ASCII-only check on the new file. **Not exercised against a real disc or a real interrupted rip at any step.** The ported functions have prior live validation from their original use in `rip-audio.ps1`, but this script's own control flow around them - the resume-track-list computation, step-skip logic, prerequisite checks - is unvalidated. One bug was caught and fixed before commit: `Complete-CurrentStep` was being called twice for Step 1 on the "all tracks already valid" path, which would have double-listed step 1 in the completion summary.

- **`continue-rip-audio.ps1` gained an explicit `-FromTrack <N>` override on its rip step, and its two drifted helper functions were re-synced with `rip-audio.ps1`.** The script's own header comment states these helpers must be "kept in sync"; the branch was cut before three fixes landed on master the same day, so both had gone stale before the script ever merged.
  - **`-FromTrack <N>` bypasses the automatic missing/invalid-track file scan entirely** and rips track `N` through the disc's actual last track via cyanrip's `-l` flag (the same mechanism auto-detection already used), trusting the caller's own knowledge of where a previous attempt broke over re-deriving it from files on disk. Motivating case, pasted by the user: a rip of "Destination Anywhere" by Jon Bon Jovi that crashed at track 9, leaving 8 good tracks plus stray files behind - where the crash message had already named the exact failed track, so re-scanning to rediscover it is both slower and less trustworthy than just being told.
  - **The total track count is always re-queried live from the disc (`-Fresh`), never read from a cached cue file** - specifically because the same flaky connection that caused the original failure can also have corrupted that cue file's own track count. Same reasoning as the `-Fresh` switch added to `rip-audio.ps1` above.
  - **A mismatch against what's on disk warns but never blocks.** If the tracks expected at `1..N-1` aren't found (or fail their integrity check), a warning names the missing ones and the rip proceeds anyway - `-FromTrack` is an explicit instruction and wins either way. The warning exists so a mistyped track number surfaces before a long rip rather than after it. Ignored with a note when `-FromStep` resolves to anything other than `rip`.
  - **`Test-TrackIntegrity` carried the exact `metaflac --test` bug fixed in `rip-audio.ps1` above** - a nonexistent metaflac option that always printed `unrecognized option` and exited 1 regardless of file validity, so every FLAC would have been classified corrupt. It went uncaught here only because this script has never been run against a real interrupted rip. Now calls `flac --test --totally-silent`, matching the fix on `rip-audio.ps1` exactly.
  - **`Get-DiscTrackCount` gained the same `-Fresh` switch** added to `rip-audio.ps1`'s copy above, required by `-FromTrack`.
  - **Deliberately not ported:** `rip-audio.ps1`'s `Test-CyanripCrashExit` helper and its broadened resume `while` loop. Those restructure this script's single-shot `Start-CyanripWithErrorDetection` invocation and are out of scope here - flagged as a follow-up rather than silently skipped, so this script still won't auto-resume a native cyanrip crash the way `rip-audio.ps1` now does.
  - README.md: two new `-FromTrack` usage examples and a parameter description covering the scan-bypass, the live track-count re-query, and the warn-don't-block behaviour.

**Testing status:** `Parser::ParseFile` reports 0 errors; whole file confirmed ASCII-only with no BOM. The fixed `Test-TrackIntegrity` was extracted from the real file and run against all 15 real FLACs at `F:\Music\Damian Marley\Welcome to Jamrock` - the same album used to find and validate the `rip-audio.ps1` fix above - all 15 correctly return `$true`. The `-FromTrack` track-list arithmetic was unit-tested in isolation across the range and its edges. **One real bug was caught that way and fixed:** PowerShell ranges descend, so `1..0` yields `@(1, 0)` rather than an empty set - `-FromTrack 1` (a valid rip-the-whole-disc invocation) would have "expected" tracks 1 and 0, printed `tracks 1-0 are assumed already present`, and warned about both. Now guarded on `-gt 1` with a distinct message for the whole-disc case. **NOT done:** no real disc, no real interrupted rip, and no live `cyanrip -I` query has been exercised end-to-end through this script's actual control flow - the same gap already disclosed for the script as a whole above. This neither introduces that gap nor closes it.

- **New `-CheckEbayPrice` switch on `rip-audio.ps1`** - prints a clickable eBay UK sold-listings search URL for the ripped album in the FILE SUMMARY, so you can check what the physical disc might be worth. Direct user request, with the exact filter combination they already use manually supplied as an example URL.
  - New `Get-EbaySoldListingsUrl` helper builds `https://www.ebay.co.uk/sch/i.html` with `_nkw=<artist> <album> CD album` (URL-encoded), `_sacat=0`, `_from=R40`, `LH_BIN=1` (Buy It Now only), `LH_ItemCondition=4` (Very Good or better), `LH_PrefLoc=1` (UK only), `rt=nc`, `LH_Sold=1` (sold listings only) - matching the user-supplied example query string exactly.
  - Off by default - purely a convenience for deciding what to do with a physical disc after ripping it, not part of the rip pipeline itself.
  - README.md: new parameter row and usage example.

**Testing status:** verified by PowerShell tokenizer parse-check (0 errors) and a manual ASCII-only check on the diff. The built URL was not opened in a browser this session to confirm it renders eBay's intended filtered search - only the string construction itself was checked against the user's example.

## 2026-08-26 (once more)

### Added
- **`rip-audio.ps1`'s Mp3tag fallback now automatically opens Mp3tag's own "Discogs Artist + Album" Tag Source dialog**, pre-filled from the loaded tags, instead of leaving the user to click through the menu themselves - matches the user's own stated habitual workflow (select all, Tag Sources, Discogs Artist + Album). Stops deliberately at the pre-filled "Search by" dialog rather than auto-clicking "Next >", so the artist/album can be reviewed/corrected before the actual Discogs query goes out.
  - Mp3tag has **no command-line switch for this** - confirmed by grepping the full command-line changelog history of the actually-installed version (3.32), which only ever covers loading files/folders on startup, never triggering a Tag Source. Driven via `System.Windows.Automation` (find the Mp3tag window, since it's single-instance and can hand off to a different PID than the one just launched) + `SendKeys` (select all, open the menu via its Alt+S mnemonic, navigate down to the target item, select).
  - New `Invoke-Mp3tagDiscogsLookup` function, called immediately after the existing `Start-Process $mp3tagPath` launch. Fully best-effort: every failure path (assemblies won't load, window never appears, foreground can't be acquired) logs and returns without throwing, so a failure here can only fall back to the pre-existing "Mp3tag opens, user drives it manually" behaviour - it can never break or block the rest of the script.
  - `SetForegroundWindow` from a background process is sometimes blocked by Windows' anti-focus-stealing protection (reproduced live during testing) - worked around with the standard `AttachThreadInput` technique.
  - **Documented fragility, not hidden risk**: Mp3tag's Tag Sources menu isn't exposed via standard Windows accessibility APIs (confirmed live - no `MenuBar` control, and no UIA-visible popup even while genuinely open), so the target item can only be reached by *position* in the menu (4 presses of Down from the top = the 5th item = "Discogs Artist + Album" on this installation's current Tag Sources configuration), not by name. Reordering, adding, or removing a Tag Source above it in Mp3tag's own settings will silently move this and make the automation open the wrong search - there's no way to detect that mismatch programmatically. Documented directly in the code comment next to the position constant.

**Testing status:** parses clean, all added lines ASCII-only. **Verified end-to-end against the real, installed Mp3tag (v3.32)** - not simulated: launched cold (no pre-existing window) against a real ripped folder, confirmed the window is found (~0.5s), foreground is acquired, and the automation lands correctly on the pre-filled "Discogs Artist + Album" search dialog with the right Artist/Album values, exactly matching the manual workflow it replaces. Tested against two different real folders. The one thing not exercised: clicking past "Next >" into actual live search results (deliberately out of scope - that step is left for the user).

## 2026-08-26 (yet again)

### Added
- **Discogs as a 4th metadata source in `search-metadata.ps1`**, preferred over the existing MusicBrainz > Deezer > iTunes chain when it returns a track count that actually matches the local files. Requires a free `DISCOGS_TOKEN` environment variable (Personal Access Token from discogs.com/settings/developers) — silently skipped and falls back to the existing behaviour unchanged when unset, so nothing breaks for anyone who doesn't set one up.
  - New `Search-Discogs` function: queries `/database/search` (artist + release title), prefers CD-format candidates when the initial result set includes non-CD editions (Discogs commonly returns cassette/vinyl/box-set entries alongside CD ones for the same title), then fetches full release details for up to 3 candidates specifically to check track count — Discogs's search response doesn't expose track count directly, unlike the other three sources.
  - **Track-count verification is deliberate, not incidental**: a Discogs match whose track count doesn't equal the local rip's is demoted below MusicBrainz rather than trusted, on the theory that a title/artist match with the wrong count usually means a different (often partial) edition matched — the exact failure mode that mismatched a "Part 2 only" release to a complete work earlier this same session via Deezer. Discogs is still surfaced in the confirmation screen's "Sources found" list either way, for visibility.
  - Wired into `Search-AllSources`'s merge logic for every field (artist, album, date, genre, track count, track titles, artwork), and into `Show-MetadataComparison`'s source summary.
  - README updated: setup instructions, workflow steps, and all source-list mentions (including `-EmbedOnly`'s artwork-only search path, which already called `Search-AllSources` and so picks this up for free).

**Testing status:** parses clean, all added lines ASCII-only. Validated against the **real, live Discogs API** (unauthenticated works too, just at a lower rate limit — sufficient for testing): searched "How to Dismantle an Atomic Bomb" by U2, correctly filtered 5 results down to 3 CD-format candidates (the other 2 were cassette editions), found the exact 11-track match with real song titles ("Vertigo", "Miracle Drug", etc.), genre, year, and artwork URL. Separately verified the mismatch-handling path: forcing an impossible track count (99) correctly exhausted all 3 candidate fetches and fell back to the first examined release rather than erroring. Not yet tested with a real `DISCOGS_TOKEN` set (none was available this session) or through the actual interactive `search-metadata.ps1` confirmation flow end-to-end - the underlying search/merge logic is verified against live data, the surrounding script wiring is not yet exercised for real.

## 2026-08-26 (continued)

### Fixed
- **Every `[Console]::KeyAvailable`/`ReadKey` confirmation prompt across the whole toolkit was broken under redirected console input** (e.g. running non-interactively) - `KeyAvailable` throws `InvalidOperationException` unconditionally in that case. Found by reproducing it live: `undo-metadata.ps1`'s "Apply undo?" prompt crashed outright with a raw stack trace. Audited and fixed all 9 sites across all 4 scripts:
  - **7 guarded polling-loop sites** (`undo-metadata.ps1`, both `rip-audio.ps1` prompts, `audit-metadata.ps1`'s shared `Read-TimedConfirmation` helper, and 3 in `search-metadata.ps1`) were previously re-throwing the same exception on every 200ms poll for the entire configured timeout (up to 30s of console spam) before falling through to their existing, already-safe null-fallback default. Now the exception breaks the loop immediately - each site's own existing timeout-fallback behaviour (auto-Yes or auto-No, whichever that site already used) is unchanged, only the 30-second wall of repeated errors is gone. Verified: loop iterations under redirected input dropped from ~150 to 1, elapsed time from ~30000ms to ~12ms.
  - **2 genuinely unguarded, bare blocking `ReadKey` calls with no timeout at all** - `undo-metadata.ps1`'s "Apply undo? [Y/n]" and `search-metadata.ps1`'s "Apply anyway? [y/N]" (artist-mismatch override). Both now wrap the read in try/catch. `search-metadata.ps1`'s was already safe-by-accident (its `-ne "Y"` check means a failed/empty read already declines) - the fix there is purely cosmetic (no more raw exception text). **`undo-metadata.ps1`'s was a genuine safety bug**: its `-eq "N"` check meant a failed read (empty `KeyChar`) was indistinguishable from someone pressing Y - a redirected console would silently *confirm* an irreversible undo, not decline it. Now fails safe: an unreadable prompt is treated as an explicit decline, matching this repo's existing "never assume consent" posture for destructive actions.

**Testing status:** all 4 scripts parse clean; all diff lines confirmed ASCII-only. Both previously-crashing bare prompts verified in isolation to decline cleanly (no exception, no silent proceed) under redirected input. The guarded-loop fix verified to break in ~12ms instead of spinning for the full timeout. Not yet re-exercised via the actual scripts end-to-end against a real interactive terminal (where none of this ever threw in the first place - the bug only manifests when these scripts are run non-interactively, e.g. by an automation tool rather than a human at a real console).

## 2026-08-26

### Fixed
- **An explicit `-Drive` value was never validated** - live incident: `-Drive G` was passed for a rip, but `G:` isn't an optical drive that exists on the machine. The script sailed straight through the header/log/directory-creation steps as if it were valid, and only cyanrip itself caught the problem a minute later, reporting *"cyanrip could not read the disc TOC -- disc may be dirty, damaged, or the wrong type"* - a message indistinguishable from a genuinely bad disc, when the real problem was a stale/mistyped drive letter. Auto-detect (when `-Drive` is omitted) already checked drives against `Win32_CDROMDrive`; an explicitly-passed `-Drive` skipped that check entirely. Now an explicit `-Drive` is matched against the same WMI drive list: a match prints a confirmation line (`Using optical drive: D: (Name)`), a clear non-match fails immediately with the actual detected drives listed and next-step guidance, and an inconclusive WMI result (zero drives detected at all, which can happen transiently for some external drives) warns but does not block, since that's an absence of evidence rather than evidence the drive is wrong.

### Added
- **Busy-drive detection (hard block) and a ripdisc-style drive listing** - follow-up to the fix above, prompted by running two rips concurrently and nearly pointing a second one at a drive already mid-rip. Every running `cyanrip` process's command line is inspected (`Win32_Process`) to determine which drive letters are currently busy, mirroring the same technique `ripdisc` uses for MakeMKV. A busy drive is now a hard block (`exit 1`), not a warning-and-confirm - matching the request that a busy drive should never be usable, not just flagged. Both the auto-detect path (single drive, multiple-drive picker) and the explicit `-Drive` path check busy state. Drives are also now always listed with their disc's volume label where Windows can read one (`Get-Volume`, e.g. `[DADS_ARMY]`) and a busy/free indicator, with `<--` marking the selected drive - the same shape as ripdisc's `MakeMKV drives:` listing. Caught two real bugs while building this: cyanrip's `-d` (drive) and `-D` (output directory) flags are case-distinct, so command-line matching must use `-cmatch` (a case-insensitive `-match` was matching `-D`'s directory argument instead); and `$Matches` is a single global variable, so a second `-match` performed on `$Matches[1]` itself (to normalize the trailing colon) silently clobbers the capture being read - fixed by copying it to its own variable first.

### Fixed
- **Busy-drive detection was silently skipped when WMI's optical-drive enumeration came back empty.** The explicit `-Drive` path's "no drives detected via WMI" branch warned and proceeded without checking busy state at all - the in-code comment claimed busy detection "can't run here," but that's not actually true: `$busyDriveLetters` is built from running `cyanrip` process command lines, entirely independent of the `Win32_CDROMDrive` list that came back empty. A drive going busy during exactly the window WMI's enumeration is transiently empty would have slipped straight through the hard block added above. Fixed: busy state is now checked on this path too, before falling through to the warn-and-proceed case.

### Added
- **Bounded, best-effort real album/artist lookup in the drive listing, replacing the generic "Audio CD" label.** Audio CDs (CDDA) have no filesystem, so `Get-Volume` always reports the literal string `"Audio CD"` for one, regardless of what's actually on the disc - unlike a DVD/data disc, which has a real ISO9660/UDF volume name. New `Get-QuickDiscIdentity` runs `cyanrip -I` (discovery only, no rip) as a real `Process` with a 5-second hard timeout: on success it shows `[Artist - Album]` in the listing instead of `[Audio CD]`; on timeout, no MusicBrainz match, or any failure, it falls straight back to the existing generic label - never blocks or errors the listing. Only attempted when the label is exactly the generic `"Audio CD"` (a real label is already useful, skip the cost) and the drive isn't busy (never queries a drive mid-rip). Verified against real hardware: a populated drive with no MusicBrainz match resolved in 920ms and correctly fell back to `null`; a deliberately slow dummy process confirmed the timeout fires at the configured bound and the child process is actually killed, not just abandoned.

## 2026-08-17

### Fixed
- **False `Tagged:` success lines** - `rip-audio.ps1` printed `Tagged: <file>` to the console and the log immediately after calling `& metaflac --set-tag=...`, without checking the result. A non-zero exit from an external executable does not raise a terminating error, so the surrounding `try/catch` never fired and tagging failures were reported as successes. Now gated on `$LASTEXITCODE`, with a yellow warning and a `WARNING:` log line on failure — the same pattern already used by the `-Reset` path in `search-metadata.ps1`.
- **Paths with spaces broke the search-metadata.ps1 handoff** - `Start-Process -ArgumentList @(...)` joins its array on spaces before handing the string to the child process, so an unquoted path was split into separate tokens. Launching `search-metadata.ps1` for an album in `C:\Music\Dylan Thomas\Under Milk Wood` bound `-Path` to `C:\Music\Dylan` and then fed `Thomas\Under`, `Milk` and `Wood` to the positional `-Artist`/`-Album` parameters, failing with *A positional parameter cannot be found that accepts argument 'Wood'*. The album then fell through to the Mp3tag manual-tagging prompt. All four affected call sites now wrap their paths in embedded quotes (with a trailing-backslash trim so the closing quote is never escaped): the `search-metadata.ps1` handoff in `rip-audio.ps1`, the same handoff in `audit-metadata.ps1` step 4, and both `explorer.exe` open-directory calls.

## 2026-04-23

### Added
- **"It's ripping time!" walk-away banner** - Coloured banner with cyanrip command summary displayed before cyanrip launches so users know they can step away (PR #117).
- **`Show-QuestionHint` helper** - Prints `[ A few more questions to answer... ]` before every major interactive prompt block (disc discovery, track selection, directory conflict), so users know to stay at the keyboard until the rip starts (PR #120).
- **Pre-rip audio backup and restore** - Before cyanrip launches, backs up all existing non-empty audio files from the output directory to `%TEMP%\ripaudio-backup-XXXX\`; after cyanrip completes, restores any files that cyanrip truncated to 0 bytes on a failed rip. Protects already-ripped tracks from destruction on a damaged-disc retry (PR #122).

### Fixed
- **Silent cyanrip failures (true root cause)** - `$Args` is a reserved PowerShell automatic variable; the `Start-CyanripWithErrorDetection` param `[string[]]$Args` was silently overridden by the (empty) automatic `$args` at call time, so every cyanrip invocation since the streaming rewrite (PR #56, 2026-02-22) launched with zero arguments and exited 0 within seconds without ripping. Renamed the parameter to `$CyanripArgs` and updated all 8 call sites (PR #113).
- **ProcessStartInfo.ArgumentList on .NET Framework 4.8** - The property does not exist on the .NET Framework that backs Windows PowerShell 5.1 (it's a .NET Core / .NET 5+ API), returning `$null` instead of an `IList<string>`. Replaced the `ArgumentList.Add()` loop with a manually quoted `$psi.Arguments` string so the launch path works on both .NET Framework and modern .NET (PR #112).
- **Silent cyanrip failure detection** - Added three guardrails in the cyanrip launch path: (1) post-rip verification that the output directory contains at least one non-empty audio file, with a diagnostic that distinguishes disc-read failure from stale-files scenarios; (2) automatic cleanup of stale audio files when the user chooses *Continue (rip all tracks)* at the no-valid-tracks prompt, so cyanrip does not refuse to overwrite them; (3) Step 2 verification now filters `Length -gt 0` so zero-byte files are not counted as ripped (PR #111).
- **PS 5.1 parse error in `Track $failedTrack:` log line** - PowerShell 5.1 parsed `$failedTrack:` as a drive-qualified variable reference (same syntax as `$env:PATH`), producing a ParserError that prevented the script from loading at all. Wrapped the variable in `${}` so the colon is a literal string character (PR #110).
- **Silent console during working rip** - After PR #113 fixed cyanrip arguments, the console remained completely silent during ripping because `add_OutputDataReceived` scriptblock events in PS 5.1 run in a different scope and cannot access closure variables from the caller. Replaced with `StreamReader.ReadLineAsync()` polling on the main thread (PR #115).
- **Partial rip tolerance** - cyanrip exits non-zero even when some tracks ripped successfully (e.g. on a scratched disc). Now checks for any non-empty audio files before deciding to abort: if at least one track exists, prints a yellow warning and continues to Step 2+ rather than hard-aborting (PR #121).

### Changed
- **cyanrip progress output** - Removed blanket suppression of `progress - XX.XX%` lines (PR #116), then reintroduced selective display: one milestone line per track per 10% bucket (10%, 20%, ..., 100%), suppressing intermediate lines to keep the console readable without going silent (PR #118).
- **Walk-away banner timing** - Banner deferred to skip the 0–9% bucket, avoiding display of nonsensical early ETAs (e.g. "424h 29m") while the disc drive spins up; first milestone shown is 10% (PR #119). Banner then moved back to pre-launch after `Show-QuestionHint` was added in PR #120 to handle the prompt-vs-rip sequencing cleanly.
- **Session documentation** - CLAUDE.md and CHANGELOG.md updated with full writeup of PRs #110–#113 (PR #114).

## 2026-03-23

### Fixed
- **False data error detection** - Regex `rip(ping)? error` matched inside cyanrip's `Ripping errors: 0` summary line, causing every rip to falsely flag the last track as having a data error; fixed with a negative lookahead (PR #106)

## 2026-03-11

### Added
- **MIT License** - Added `LICENSE` (MIT, (c) 2026 Stephen Beale), making the project's terms explicit rather than "provided as-is for personal use" (PR #102)
- **PowerShell Gallery manifest** - Added `RipAudio.psd1` with module metadata, `PowerShellVersion = '5.1'`, `CompatiblePSEditions = @('Desktop', 'Core')`, a `FileList` covering all five scripts and the docs, and a `PrivateData.PSData` block carrying PSGallery tags, `LicenseUri`, `ProjectUri`, and release notes (PR #102)
- **README installation options** - The Installation section now offers *Option A: PowerShell Gallery (recommended)* (`Install-Module RipAudio`) above the existing manual steps, which became *Option B: Manual*; the License section now points at the MIT `LICENSE` file (PR #102)

### Fixed
- **SiteGround affiliate art removed in error** - PR #102 also stripped the six-line SiteGround affiliate block from `Show-CoffeeBadge` in `rip-audio.ps1`, `audit-metadata.ps1`, `search-metadata.ps1`, and `undo-metadata.ps1`. That removal was not intended: the licence/manifest prep and the affiliate art are independent, and the art was meant to stay. Restored in all four scripts (PR #103)

## 2026-03-02

### Added
- **Mp3tag fallback prompt** - When all metadata searching fails (MusicBrainz, CDDB, search-metadata.ps1), prompts to open Mp3tag desktop app pointed at the album folder for manual tagging; auto-detects Mp3tag install location, 30s auto-Yes timeout (PR #91)
- **UTF-8 encoding for rip-audio.ps1** - Added `[Console]::OutputEncoding = UTF8` to fix garbled characters in cyanrip output (PR #88)

### Fixed
- **Disc metadata parsed from cyanrip output** - `Get-DiscMetadata` now extracts Album, Artist, Disc number, Total discs, and Release ID directly from cyanrip's `-I` output instead of making a separate MusicBrainz API call; eliminates redundant network request and avoids API parameter errors (PR #88)
- **Disc ID regex false match** - Regex now requires colon after `DiscID` to avoid matching "DiscID has a matching stub" (which captured "has" as the disc ID); added URL `&id=` parameter fallback for stub cases (PR #88)
- **MusicBrainz stub disc handling** - Discs with incomplete MusicBrainz stubs now correctly fall through to CDDB fallback and generic names with `-N` flag, instead of failing with exit code 1 (PRs #89, #90)
- **MusicBrainz discid API URL** - Removed invalid `releases` and `media` inc parameters from the discid endpoint (releases are returned by default); fixes API errors on discs not parsed from cyanrip output (PRs #88, #90)

## 2026-02-24

### Added
- **Artist mismatch detection** - Compares folder artist vs search result artist after metadata search; auto-skips in batch mode (`-Recurse`), prompts `[y/N]` in interactive mode (PR #79)
- **Undo metadata** - New `undo-metadata.ps1` script reverses tag changes, file renames, and cover art downloads using structured `UNDO_*` entries from `search-metadata.ps1` log files; supports `-DryRun` (PR #80)
- **Structured undo logging** - `search-metadata.ps1` now logs `UNDO_BASELINE`, `UNDO_RENAME`, and `UNDO_COVER_ART` entries before destructive operations (PR #80)

### Fixed
- **Coffee badge border** - Widened box from 53 to 60 chars, fixed URL row that was 52 chars (misaligned border), changed text to "Consider buying me a coffee!" (PR #78)

## 2026-02-23

### Added
- **Buy me a coffee badge** - ASCII art coffee cup with clickable URL in success summaries, drawn via `[char]` casts to stay ASCII-safe for PS 5.1 (PRs #70, #75, #76, #77)
- **Cover art embedding** in `rip-audio.ps1` - Embeds downloaded art into FLAC files via `metaflac --import-picture-from` (PR #68)
- **Drive auto-detection** - `-Drive` and `-OutputDrive` default to auto-detect via `Get-CimInstance Win32_CDROMDrive` (PR #68)

### Fixed
- **Multi-disc detection** - Added `+discids` to MusicBrainz URLs so disc number is populated (PR #68)
- **UTF-8 encoding** - Set `[Console]::OutputEncoding` to UTF8 for metaflac output in `search-metadata.ps1` and `audit-metadata.ps1` (PR #69)
- **PS 5.1 parse errors** - Replaced em dashes in string literals with ASCII-safe alternatives (PR #73)
- **metaflac PATH refresh** - `Assert-MetaflacInstalled` now refreshes PATH from registry before checking (PR #74)
- **Generic album tags** - Falls back to folder name when ALBUM tag is "Unknown disc..." or "Track N" (PR #71)

## 2026-02-22

### Added
- **Auto-discover disc metadata** - `-album` now optional; queries disc via `cyanrip -I`, looks up MusicBrainz for artist/album/disc position (PR #56)
- **Real-time cyanrip output** - Streams stdout/stderr to console during rip via `StreamReader` background threads (PR #56)
- **Resume interrupted rips** - Detects completed tracks, offers Resume/Re-rip/Abort menu (PR #54)
- **Embed-only mode** - `-EmbedOnly` flag for 2-step workflow (scan + cover art) without metadata search (PR #45)
- **Embed cover art into FLAC** - Step 5 of `search-metadata.ps1` now embeds art into FLAC metadata (PR #44)
- **Combined audit + fix pipeline** - `audit-metadata.ps1` runs 4-step pipeline with continue/exit prompts (PR #41)
- **Audit metadata script** - `audit-metadata.ps1` scans for missing tags and cover art, copies to staging (PR #38)
- **Rename confirmation timeout** - Auto-proceeds after 30 seconds with no input (PR #39)
- **Prefix album matching** - Leading-word prefix match for EmbedOnly batch mode, with user prompt on partial matches (PRs #59, #60)

### Fixed
- **Path sanitisation** - Strip illegal Windows chars from album/artist directory names (PR #57)
- **Progress spam filter** - Suppress cyanrip `progress - XX.XX%` lines from console (PR #58)

## 2026-02-21

### Added
- **Recurse flag** - `-Recurse` processes all subdirectories containing FLAC files with per-album error handling and batch summary (PR #33)
- **Dry run flag** - `-DryRun` previews all changes without writing to disk (PR #34)
- **AccurateRip verification** - Parses cyanrip AR output with per-track reporting (PR #31)
- **Multiple output formats** - Comma-separated `-format "flac,mp3"` for parallel encoding (PR #30)
- **Quality parameter** - `-Quality` for lossy format bitrate control (PR #29)
- **Queue mode** - `-Queue` and `-ProcessQueue` for batch ripping with file locking (PR #28)
- **CDDB fallback** - Queries gnudb.org when MusicBrainz has no match (PR #28)
- **Path length validation** - Checks against Windows MAX_PATH before rip (PR #27)
- **RequireMusicBrainz** - `-RequireMusicBrainz` stops rip if disc not in MusicBrainz (PR #26)

## 2026-02-18

### Added
- **search-metadata.ps1** - Multi-source metadata search, tag, and rename script (MusicBrainz + iTunes + Deezer) with 6-step workflow (PR #22)
- **Music API cover art** - Replaced book-oriented sources with iTunes and Deezer APIs in `rip-audio.ps1` and `get-metadata.ps1` (PR #20)

## 2026-02-01

### Added
- **Initial release** - `rip-audio.ps1` with cyanrip integration, 4-step workflow, MusicBrainz lookup, session logging, drive readiness checks, console close protection
- **get-metadata.ps1** - MusicBrainz metadata lookup and CUE file generation
