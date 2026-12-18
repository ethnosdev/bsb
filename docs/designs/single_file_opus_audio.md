# Dual-Voice Single-File Opus Audio Architecture (Kokoro Narration & Pure-Dart Ogg-to-CAF Remuxing)

*   **Author:** suragch
*   **Status:** Proposed (Updated with Dual-Voice Design & Corpus Verification)
*   **Date:** 2026-12-18

--------------------------------------------------------------------------------

## Overview

This design migrates the Berean Standard Bible (BSB) app's audio from streamed Bob Souer MP3s (and the unpublished Barry Hays local-MP3 branch) to a **dual-voice, single-file Opus offline audio** distribution generated with **Kokoro-82M** (`/Users/suragch/Dev/ethnosdev/public_domain/bsb-audio`) and hosted on Cloudflare R2 (`https://bsb.ethnos.dev/audio/`):

| Voice | UI Label | ID / Path Slug | Length | Total Size | Sample URL |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Female** | `Female` | `afbella` | 77.20 hours | **548.28 MB** | `https://bsb.ethnos.dev/audio/afbella/01_GEN_001.opus` |
| **Male** | `Male` | `amliam` | 67.63 hours | **499.53 MB** | `https://bsb.ethnos.dev/audio/amliam/13_1CH_001.opus` |

Both editions are already synthesized, verified across all 1,189 chapters (31,086 verses, 100% 1-to-1 match with `database.db`), loudness-normalized to `-16 LUFS` (`OpusHead.output_gain == 0`), encoded as **16 kbps mono Ogg Opus** with uniform 20 ms (`960`-sample) packets, and uploaded to Cloudflare.

To avoid hosting or downloading duplicate container formats per chapter, bumping Android `minSdk` to 28, or replacing `just_audio` with a bundled C/FFmpeg player, the server hosts **one standard Ogg Opus (`.opus`) file per chapter per voice**. Android plays downloaded `.opus` files natively via Media3 `OggExtractor` + `MediaCodec`. On iOS (15.0+) and macOS (12.0+)—where `AVPlayer` natively decodes Opus (`kAudioFormatOpus`) inside Apple's Core Audio Format (`.caf`) container but does not demux Ogg containers across iOS 15–18 / macOS 12–15—a zero-dependency pure-Dart remuxer losslessly re-wraps the compressed Opus packets into a spec-compliant `.caf` file (with a complete `pakt` seek table) immediately after download before committing the file atomically to disk.

Users choose between the **Female** and **Male** voices the first time they attempt to play audio, with built-in instant **Preview ("In the beginning...")** buttons backed by tiny bundled Genesis 1:1 Opus clips (~7 KB each). Users can switch voices anytime from the expanded audio player sheet or Settings, and both voices' downloaded chapters are stored and managed independently on disk.

## The Problem

1.  **Prohibitive MP3 size for offline listening:** Traditional MP3 Bible audio (~4.05 GB for 105 kbps MP3) discourages multi-book offline downloads and increases egress and low-storage failures. At 16 kbps mono Opus, an entire Bible voice drops to **~500–548 MB** (an ~86–88% reduction).
2.  **Cross-platform Opus container incompatibility under `just_audio`:** Both Android and Apple ship OS-native Opus decoders, but their native media frameworks (`Media3 ExoPlayer 1.4.1` on Android; `AVPlayer` on iOS 15+ / macOS 12+) do not share a reliable common Opus container across the app's deployment targets:
    *   `.opus` / `.ogg` plays natively on Android but fails in Apple `AVPlayer`.
    *   `.caf` plays natively in Apple `AVPlayer` but has no extractor in Media3.
    *   Opus in `.mp4` / `.m4a` fails on older iOS 15–16 / macOS 12–13 `AVPlayer` targets and hits Media3 1.4.1's `Mp4Extractor` `dOps` big-endian `PreSkip` bug (`#3431`, dropping ~299 ms of initial audio and desynchronizing verse timings).
3.  **Single-narrator assumptions in the current app & database:** The current codebase assumes a single fixed narrator (`hays`), a single URL prefix (`BSB_01_Gen_001.mp3`), single-voice `audio_timings` and `audio_chapter_sizes` schemas, contiguous (≤1 ms gap) verse timings, and a single flat storage directory (`<AppSupport>/audio/hays/`).
4.  **First-play voice selection & preview UX:** Offering two voices requires an intuitive, zero-latency first-play voice chooser (merging with the existing offline download notice) with instant sample playback for each voice, plus seamless voice switching and multi-voice storage management.

## Goals

*   Host **one single `.opus` (Ogg Opus) file per chapter per voice** on Cloudflare R2 (`https://bsb.ethnos.dev/audio/afbella/` and `https://bsb.ethnos.dev/audio/amliam/`) using canonical `{book:02d}_{USFM}_{chapter:03d}.opus` filenames (e.g., `01_GEN_001.opus`, `13_1CH_001.opus`, `56_TIT_001.opus`).
*   Keep `just_audio`, `audio_service`, `audio_session`, and Android `minSdk = flutter.minSdkVersion` (API 24) unchanged—zero new native dependencies, zero binary size bloat, and 0% Android device loss.
*   Play `.opus` files directly on Android via Media3 `OggExtractor` + `MediaCodec`, and losslessly remux downloaded `.opus` bytes into `.caf` on iOS and macOS via pure-Dart `OggOpusToCafRemuxer` during atomic download finalization.
*   Provide **Female** and **Male** voice selection on first audio playback via a combined **"Choose Audio Voice"** dialog (replacing the standalone first-download notice), complete with instant offline **Preview** buttons playing bundled Genesis 1:1 clips (*"In the beginning God created the heavens and the earth."*).
*   Allow users to switch voices anytime from both the **expanded audio player sheet** (voice chip) and **Settings → Audio**, reloading active playback at the current chapter and verse in the newly selected voice (downloading if needed).
*   Store both voices' downloaded files independently (`<AppSupport>/audio/afbella/` and `<AppSupport>/audio/amliam/`) and let users view, download, and delete either voice via a `Female` / `Male` segmented selector in `Settings → Audio Downloads`.
*   Preserve every existing playback capability with millisecond accuracy: live verse highlighting and auto-scroll, Play from Verse, Passage Range playback, Prev/Next verse stepping, Repeat Verse / Repeat Range (50 ms boundary polling), Pause After Verse (with silence keepalive), variable speed (`0.75x`–`2.0x`), near-end pre-download, offline playback, and lock-screen/notification controls.
*   Bundle both voices' exact timings and `.opus` chapter sizes in `database.db` (DB version `37` → `38`) using compact `voice_id INTEGER` + `WITHOUT ROWID` tables (~560 KB/voice uncompressed, ~220 KB compressed) from vendored TSVs in `database_builder/audio_timings/` (keeping `hays/` and `souer/` archived), and migrate upgrading Bob Souer users cleanly.

## Non-Goals

*   Hosting or serving dual container sets (`.opus` + `.caf`) on the CDN.
*   Replacing `just_audio` with `media_kit` (`libmpv`/FFmpeg) or writing a custom `libopus` + `AVAudioEngine` renderer.
*   Raising Android `minSdk` to API 28 (required for xHE-AAC).
*   Bundling or running Kokoro neural TTS on-device.
*   Keeping Bob Souer or Barry Hays as runtime-selectable narrators.
*   Whole-Bible / Old Testament / New Testament one-tap bulk downloads (deferred to a follow-up PR; this rollout keeps per-book and per-chapter downloads).
*   Supporting web, Windows, or Linux audio targets.

## Finalized Design Decisions

All product and architectural questions from the design review are resolved:

1.  **Voice Labels & AI Disclosure:** Display simple labels **`Female`** and **`Male`** across the first-play picker, expanded player chip, Settings, Audio Downloads, and lock-screen metadata (`Berean Standard Bible (Female)` / `(Male)`). Show a brief AI narration disclosure note in Settings / Audio Downloads (e.g., *"Public-domain AI narration (Kokoro)"*).
2.  **Voice Preview Clips:** Bundle two tiny local Opus clips (~7 KB each, ~14 KB total) sliced directly from Genesis 1:1 (*"In the beginning God created the heavens and the earth."*) of `01_GEN_001.opus` for each voice. Previews play instantaneously (even offline) and faithfully match the actual 16 kbps Opus quality.
3.  **First-Time Flow & Migration:** Combine voice selection and the offline download notice into a single **"Choose Audio Voice"** dialog triggered on first play whenever no voice is saved yet. Because Barry Hays was never published publicly (users upgrade directly from Bob Souer), `migrateAudioNarratorIfNeeded()` bumps `audioNarratorVersion` → `'kokoro'` to clear Bob Souer's saved resume position once. No runtime `audio/hays/` filesystem cleanup is added (avoiding permanent startup checks on production devices for an unpublished narrator; local Barry Hays dev builds can simply be uninstalled once).
4.  **Switching Voices Later:** Users can change voices from both the **expanded audio player sheet** (a voice chip next to Repeat & Context) and **Settings → Audio** (an `Audio Voice` tile). Switching while audio is loaded/playing stops/reloads the current chapter at the current verse in the new voice (downloading it first if needed, preserving play/pause state and context/range).
5.  **Multi-Voice Storage & Audio Downloads UI:** Both voices' downloaded files coexist independently on disk under `<AppSupport>/audio/afbella/` and `<AppSupport>/audio/amliam/`. `Settings → Audio Downloads` (`AudioManagerPage`) includes a `Female` / `Male` `SegmentedButton` at the top to inspect, download, and delete either voice's files independently (without changing the active playback voice). `SettingsPage` displays total downloaded bytes across both voices.
6.  **Bulk Downloads:** Defer Whole-Bible / Old / New Testament bulk downloads to a follow-up PR; keep per-book and per-chapter downloads for this rollout.
7.  **Vendored Database Inputs & Multi-Voice Scaling:** Import `bsb-audio` `.timings.json` and `.opus` file sizes into compact per-voice TSVs (`afbella/timings.tsv`, `afbella/sizes.tsv`, `amliam/timings.tsv`, `amliam/sizes.tsv` — ~1.3 MB total instead of 34 MB across 2,378 JSON files) under `database_builder/audio_timings/`, keeping `hays/` and `souer/` archived in git. Store them in `database.db` using `voice_id INTEGER` + `WITHOUT ROWID` (~560 KB/voice uncompressed, ~220 KB compressed), which scales cleanly to ~6–8 voices (e.g., adding British English Female/Male later) without needing separate downloadable timing packs, while keeping `ChapterTimingsLoader` abstracted if dynamic downloadable packs are ever needed for 10+ voices.

## Mandatory Pre-Implementation Gate (Phase 0 Spike)

Before wiring the full app UI and database changes, run a short hardware spike to verify:

*   **Hardware Playback Gate:** Verify on real iOS (ideally iOS 15/16 + latest iOS), macOS (12+), and Android devices that the actual Cloudflare/corpus `01_GEN_001.opus` (Android) and its `OggOpusToCafRemuxer` `.caf` output (iOS/macOS) play through `BsbAudioHandler` (`just_audio` 0.10.6) with:
    *   Exact `duration` matching the source audio within ±10 ms.
    *   Zero-tolerance verse seeking (`seek(vt.start)`) across Verse 1, mid-chapter, and final verse without backward stalls or >20 ms offset.
    *   Clean `0.75x`, `1.0x`, `1.25x`, `1.5x`, `1.75x`, and `2.0x` playback with `AVAudioTimePitchAlgorithmTimeDomain` (Apple) and `SonicAudioProcessor` (Android).
    *   Clean Repeat Verse tight loops (50 ms polling) and Pause After Verse lock-screen background resume across Kokoro's natural ~0.7–1.0 s inter-verse silence gaps.
*   **CDN Header Check:** Verify `HEAD`/`GET` on `https://bsb.ethnos.dev/audio/afbella/01_GEN_001.opus` and `https://bsb.ethnos.dev/audio/amliam/13_1CH_001.opus` returns HTTP `200`, valid `Content-Length`, no redirects, and a `Content-Type` accepted by `_allowedContentTypes` (`audio/opus`, `audio/ogg`, `application/ogg`, or `application/octet-stream`).

## Critical User Journeys (CUJs)

### CUJ 1: First-Time Audio Play & Voice Preview
*   **Given:** A new user (or a user upgrading from Bob Souer) has no saved `audioVoice` preference and taps Play on Genesis 1 (or long-presses a verse → Play).
*   **When:** `AudioPlaybackManager` checks for a selected voice before downloading.
*   **Then:** The **"Choose Audio Voice"** dialog appears showing **Female** and **Male** options, each with a **Preview** play/stop button that immediately plays the bundled Genesis 1:1 clip (*"In the beginning God created the heavens and the earth."*), plus a brief note that chapters download for offline listening and can be changed anytime in Settings. Tapping a preview stops any currently playing preview. Once the user selects a voice and taps **Download & Play**, the choice is persisted, the preview player stops, and Genesis 1 downloads and plays in that voice. Tapping **Cancel** aborts playback without saving a voice or downloading anything.

### CUJ 2: Chapter Download & Playback on Android (Direct `.opus`) and Apple (`.opus` → `.caf`)
*   **Given:** The user has selected `Female` (`afbella`) and taps Play on Genesis 1 (not yet downloaded).
*   **When:** `AudioDownloadService.downloadChapter(AudioVoice.female, 1, 1)` fetches `https://bsb.ethnos.dev/audio/afbella/01_GEN_001.opus` (~593 KB).
*   **Then:**
    *   The bytes stream to `<AppSupport>/audio/afbella/01_GEN_001.opus.part` with HTTP `200`, `Content-Type`, and `Content-Length` checks.
    *   **Android:** `validateOggOpus` runs in `Isolate.run`, checks cancellation, and atomically renames `.opus.part` → `01_GEN_001.opus`.
    *   **iOS / macOS:** `Isolate.run(() => remuxOggOpusFileToCaf(opusPart, cafPart))` remuxes losslessly (~5–15 ms), deletes `.opus.part`, re-checks cancellation, atomically renames `.caf.part` → `01_GEN_001.caf`, and records `.caf` bytes in `storageNotifier`.
    *   `BsbAudioHandler` loads the local file with `afbella` timings from `database.db` and plays with millisecond-accurate verse highlighting, auto-scroll, speed, Repeat, Pause After Verse, and lock-screen controls.

### CUJ 3: Switching Voices Mid-Playback
*   **Given:** The user is listening to Psalm 23 verse 4 in the **Female** voice (either playing or paused).
*   **When:** They open the expanded audio player sheet, tap the **Female** voice chip, audition **Male** via the preview button (which pauses main playback while auditioning or stops cleanly), and select **Male**.
*   **Then:** `AudioPlaybackManager.setVoice(AudioVoice.male)` persists the new voice, keeps all downloaded `Female` files untouched on disk, checks if `amliam/19_PSA_023` is downloaded (downloading it with the normal progress indicator if not), loads `amliam` timings for Psalm 23, seeks to the start of **verse 4** in the Male timings, and resumes playback (or remains paused at verse 4 if previously paused).

### CUJ 4: Multi-Voice Download & Storage Management (`Settings → Audio Downloads`)
*   **Given:** A user opens `Settings → Audio`.
*   **When:** They see the **Audio Voice** setting (showing `Female` or `Male`, tapping opens the voice picker with preview buttons) and **Audio Downloads** (showing total bytes used across both voices). They tap **Audio Downloads**.
*   **Then:** `AudioManagerPage` shows the attribution line (*"Public-domain AI narration (Kokoro)"*), a **`Female` | `Male`** `SegmentedButton` (defaulting to the user's active voice), storage used for the selected voice (plus combined total if both voices have downloads), a voice-scoped `Delete All` button, and all 66 books with that voice's exact pre-download sizes from `database.db`. Deleting a chapter/book/all for **Male** cancels/deletes only `amliam` files and never stops **Female** playback if Female is currently playing.

### CUJ 5: Corrupt or Truncated Payload Handling
*   **Given:** A captive portal or faulty response returns HTTP `200` with `application/octet-stream` and invalid/truncated bytes.
*   **When:** `AudioDownloadService` validates (Android) or remuxes (Apple) the `.opus.part` file.
*   **Then:** Ogg capture (`OggS`), CRC-32, `OpusHead`, or packet validation rejects the payload with `OggOpusFormatException`, deletes all `.part` files, and surfaces `AudioDownloadErrorKind.corruptResponse` without committing broken files.

### CUJ 6: Upgrading from Bob Souer
*   **Given:** An existing user upgrades from a Bob Souer release (DB v37 or earlier, saved `lastAudioPositionMs` from Bob Souer).
*   **When:** The app starts on DB v38.
*   **Then:** `DatabaseHelper` installs DB v38 with `afbella` and `amliam` timings and chapter sizes (`annotations.db` untouched), `UserSettings.migrateAudioNarratorIfNeeded()` resets `lastAudioBookId`/`Chapter`/`PositionMs` once and records `audioNarratorVersion = 'kokoro'`, and on first play the user is greeted with the **"Choose Audio Voice"** dialog.

## Technical Plan (Architecture)

### 1. Component Architecture

```text
+-----------------------------------------------------------------------------+
| Cloudflare R2 Hosting (https://bsb.ethnos.dev/audio/)                       |
|  - /afbella/01_GEN_001.opus .. 66_REV_022.opus (548.28 MB, 16 kbps mono)    |
|  - /amliam/01_GEN_001.opus  .. 66_REV_022.opus (499.53 MB, 16 kbps mono)    |
|  (Verified: -16 LUFS, output_gain=0, 20ms/960-sample packets, single Ogg)   |
+-------------------------------------+---------------------------------------+
                                      | HTTPS GET (single .opus file per OS)
                                      v
+-----------------------------------------------------------------------------+
| AudioDownloadService (Voice-Aware Facade)                                   |
|  - Storage: <AppSupport>/audio/{voice.id}/{BB}_{USFM}_{CCC}.{opus|caf}      |
|  - Indexes both voices into AudioStorageSnapshot                            |
|  - Streams to <stem>.opus.part; validates HTTP 200, MIME, Content-Length    |
|                                                                             |
|  +-----------------------------+      +----------------------------------+  |
|  | Android                     |      | iOS 15+ & macOS 12+              |  |
|  |  Isolate.run(validateOpus)  |      |  Isolate.run(OggOpusToCafRemuxer)|  |
|  |  rename(.opus.part -> .opus)|      |  .opus.part -> .caf.part         |  |
|  |                             |      |  re-check cancel                 |  |
|  |                             |      |  rename(.caf.part -> .caf)       |  |
|  |                             |      |  delete(.opus.part)              |  |
|  +--------------+--------------+      +----------------+-----------------+  |
+-----------------|--------------------------------------|--------------------+
                  v                                      v
+-----------------------------------------------------------------------------+
| BsbAudioHandler & AudioPlaybackManager (just_audio 0.10.6 + audio_service)  |
|  - Tracks active AudioVoice; loads voice-scoped files & DB verse timings    |
|  - Android: ProgressiveAudioSource(file://...opus) -> Media3 OggExtractor   |
|  - Apple:   ProgressiveAudioSource(file://...caf)  -> AVPlayer + pakt seek  |
|  - VoicePreviewPlayer: plays bundled ~7 KB Gen 1:1 sample clips offline     |
+-----------------------------------------------------------------------------+
```

### 2. Verified Corpus Properties (`public_domain/bsb-audio`)

Inspection of `/Users/suragch/Dev/ethnosdev/public_domain/bsb-audio` confirmed all audio and timing invariants:

*   **Audio encoding (both `af_bella` and `am_liam`):**
    *   2-pass EBU R128 loudness normalization (`-16 LUFS`, `-1.0 dBTP`) applied on 24 kHz WAV prior to Opus encoding; verified `OpusHead.output_gain == 0` (ensuring identical volume on Android and Apple).
    *   Encoded with `libopus` at `16k` mono (`-ar 48000 -ac 1 -application voip`), `pre_skip == 312`, `channelMappingFamily == 0`, single Ogg logical bitstream per file, and uniform 20 ms (`960` samples @ 48 kHz) single-frame packets (TOC configs 13 & 15, code 0).
*   **Filenames:** `{bookNum:02d}_{UPPER_USFM}_{chapter:03d}.opus` (matching `bookIdToAbbreviationMap` in `database_builder/lib/src/book_id.dart` for all 66 books, including `56_TIT_001.opus` — no `BSB_` prefix, no mixed case, no `Tts` special case).
*   **Verse timings (`*.timings.json`):**
    *   Exact 1-to-1 coverage of all **31,086** verses (`reference % 1000 > 0`) in `database.db` across all 1,189 chapters for both `af_bella` and `am_liam` (0 missing, 0 extra, 0 overlaps).
    *   Each file contains `chapter_intro` (`verse: null`), optional Psalm `superscription` (`verse: 0`, 116 chapters), and `verse` (`verse >= 1`) entries. Only `type == 'verse'` (`verse >= 1`) rows are imported into `audio_timings` (matching existing app behavior where intros/superscriptions play prior to verse 1 with `currentVerse == null`).
    *   **Non-overlapping inter-verse silence gaps:** Unlike Barry Hays's strictly contiguous timings, Kokoro timings have natural pauses between `verse[i].end` and `verse[i+1].start` (up to ~1.03 s for `af_bella`, ~0.83 s for `am_liam`).
        *   `BsbAudioHandler._onPositionUpdated` + `_onVerseEnded` already handles gaps cleanly: at `verse[i].end`, `_onVerseEnded` either triggers Pause After Verse (right after speech ends, resuming cleanly at `verse[i+1].start`) or sets `_expectedActiveVerse = nextTiming`, and the `<5 s` boundary guard holds verse `i`'s highlight through the silence gap until `position >= verse[i+1].start`.
        *   We will add dedicated unit tests in `bsb_audio_handler_test.dart` covering non-contiguous inter-verse gaps across normal playback, Repeat Verse, Repeat Range, and Pause After Verse.

### 3. Pure-Dart Ogg Opus → CAF Remuxer (`ogg_opus_to_caf.dart`)

The remuxer converts a single-stream Ogg Opus byte stream (RFC 3533 + RFC 7845) into a minimal, Apple-canonical Core Audio Format v1 `.caf` file with **zero audio decoding or re-encoding**—raw compressed Opus packets are copied verbatim into the CAF `data` chunk.

#### 3.1 Ogg Opus Demuxing (Input Validation & Packet Extraction)
1.  **Ogg page loop (RFC 3533):**
    *   Verify 4-byte capture pattern `"OggS"` (`0x4F 0x67 0x67 0x53`) and `version == 0`.
    *   Read `headerType` (`0x01` continued, `0x02` BOS, `0x04` EOS), `granulePosition` (uint64 LE), `bitstreamSerial` (uint32 LE), `pageSequence` (uint32 LE), `pageSegments` (uint8), and the lacing table.
    *   Enforce **single logical bitstream**: record `bitstreamSerial` on page 0 (require BOS `0x02`) and reject any mismatched serial or second BOS.
    *   Verify Ogg CRC-32 (polynomial `0x04C11DB7`, direct non-reflected, init `0`, no final XOR) on every page.
    *   Reassemble logical packets across lacing segments (`255` continues; `< 255` terminates) and across pages (`headerType & 0x01 != 0`).
    *   Track `lastAudioGranulePosition` from the final non-`-1` audio page granule position.
2.  **`OpusHead` packet (Packet 0, RFC 7845 §5.1):**
    *   Verify length `>= 19`, signature `"OpusHead"`, `version == 1`, `channelCount` (`1` or `2`), `channelMappingFamily == 0`, and read `preSkip` (uint16 LE, `312`) and `outputGain` (int16 LE).
3.  **`OpusTags` packet (Packet 1, RFC 7845 §5.2):**
    *   Verify signature `"OpusTags"` and skip.
4.  **Audio packets (Packets 2..N):**
    *   Require at least 1 non-empty audio packet.
    *   Inspect RFC 6716 §3.1 TOC byte (byte 0) to compute exact 48 kHz sample count (`packetFrames = frameDurationSamples48k * frameCountInPacket`):
        *   `config = toc >> 3` (0..31) → 32-entry `const List<int>` mapping to `120`, `240`, `480`, `960`, `1920`, or `2880` samples.
        *   `code = toc & 0x03`: `0` → 1 frame; `1` or `2` → 2 frames; `3` → `packet[1] & 0x3F` frames (validate `packet.length >= 2` and `1..48`).
    *   Track `totalDecodedFrames`, each packet's `(byteLength, packetFrames)`, and whether `packetFrames` is constant across all packets (`960` for our corpus).

#### 3.2 CAF Binary Layout (Output Format)
All multi-byte integers and floats are **big-endian**. No `kuki` or `free` chunk is needed by Apple CoreAudio for mono/stereo `kAudioFormatOpus`.

```text
Offset   Size        Field / Chunk
------   ---------   ------------------------------------------------------------
0        8 B         CAF File Header: 'caff' (4B), fileVersion=1 (u16), flags=0 (u16)

8        12 + 32 B   'desc' (Audio Description Chunk, size = 32):
                       mSampleRate        = 48000.0 (float64 BE — Opus 48 kHz clock)
                       mFormatID          = 'opus'  (0x6F707573)
                       mFormatFlags       = 0       (u32)
                       mBytesPerPacket    = 0       (u32 — VBR sizes in 'pakt')
                       mFramesPerPacket   = 960     (u32 — or 0 if variable frames/pkt)
                       mChannelsPerFrame  = 1 or 2  (u32 — from OpusHead)
                       mBitsPerChannel    = 0       (u32)

52       12 + 12 B   'chan' (Channel Layout Chunk, size = 12):
                       mChannelLayoutTag          = 0x00640001 (Mono) / 0x00650002 (Stereo)
                       mChannelBitmap             = 0 (u32)
                       mNumberChannelDescriptions = 0 (u32)

76       12 + P B    'pakt' (Packet Table Chunk, size = 24 + varints.length):
                       mNumberPackets     = N (i64 BE)
                       mNumberValidFrames = validFrames (i64 BE)
                       mPrimingFrames     = preSkip (i32 BE)
                       mRemainderFrames   = remainderFrames (i32 BE)
                       packetTableData    = big-endian base-128 varints:
                         - if mFramesPerPacket != 0: encode(byteLength) per packet
                         - if mFramesPerPacket == 0: encode(byteLength), encode(frames)

88 + P   12 + 4 + D  'data' (Audio Data Chunk, size = 4 + totalPacketBytes):
                       mEditCount         = 0 (u32 BE)
                       audioBytes         = concatenated raw Opus packets 0..N-1
```

*   **Sample-accurate trimming:** `validFrames = max(0, min(lastAudioGranulePosition - preSkip, totalDecodedFrames - preSkip))` and `remainderFrames = max(0, totalDecodedFrames - preSkip - validFrames)`, preserving `preSkip + validFrames + remainderFrames == totalDecodedFrames`.
*   **Overhead:** At 16 kbps Opus (typically ~40 bytes/packet), every `pakt` varint is 1 byte, adding ~50 bytes/sec (~13–14 MB across an entire 77-hour Bible — ~2.5% overhead).
*   **Android validation reuse:** Expose `void validateOggOpus(Uint8List bytes)` from the same module so Android also validates downloaded `.opus.part` files before committing to disk.

### 4. Dual-Voice Domain Model & Database Schema (DB v37 → v38)

#### 4.1 `AudioVoice` Enum (`audio_models.dart`)
```dart
enum AudioVoice {
  female(
    id: 'afbella',
    dbId: 1,
    label: 'Female',
    sampleAssetPath: 'assets/audio/sample_afbella.opus',
  ),
  male(
    id: 'amliam',
    dbId: 2,
    label: 'Male',
    sampleAssetPath: 'assets/audio/sample_amliam.opus',
  );

  final String id; // Matches SharedPreferences, Cloudflare folder, and local dir
  final int dbId;  // Compact integer key for SQLite WITHOUT ROWID tables
  final String label;
  final String sampleAssetPath;
  const AudioVoice({
    required this.id,
    required this.dbId,
    required this.label,
    required this.sampleAssetPath,
  });

  static AudioVoice? tryFromId(String? id) => switch (id) {
    'afbella' => AudioVoice.female,
    'amliam' => AudioVoice.male,
    _ => null,
  };
}
```
*(Using string slug `id` = `'afbella'` / `'amliam'` in SharedPreferences, `<AppSupport>/audio/<id>/`, and Cloudflare URLs keeps folders/URLs self-documenting and extensible to future accents like `'bfemma'` / `'bmgeorge'`, while `dbId` (`1`, `2`, ...) keeps the SQLite primary keys compact.)*

#### 4.2 Database Schema Changes (`database_builder/lib/src/schema.dart`)
*   **`audio_timings`:**
    ```sql
    CREATE TABLE IF NOT EXISTS audio_timings (
      voice_id INTEGER NOT NULL,
      reference INTEGER NOT NULL,
      start_ms INTEGER NOT NULL,
      end_ms INTEGER NOT NULL,
      PRIMARY KEY (voice_id, reference)
    ) WITHOUT ROWID;
    ```
    *   Measured in the existing `database.db` via `dbstat`: one voice (31,086 rows) occupies **540 KB** uncompressed (~220 KB compressed). With `voice_id INTEGER` + `WITHOUT ROWID`, there is no redundant rowid B-tree and no repeated text slug per row—each voice costs only **~560 KB** in `database.db` (~1.1 MB total for 2 voices; ~2.2 MB if 2 British English voices are added later), and `WHERE voice_id = ? AND reference >= ? AND reference < ? ORDER BY reference ASC` hits the clustered primary-key B-tree directly.
*   **`audio_chapter_sizes`:**
    ```sql
    CREATE TABLE IF NOT EXISTS audio_chapter_sizes (
      voice_id INTEGER NOT NULL,
      book_chapter INTEGER NOT NULL,
      size_bytes INTEGER NOT NULL,
      PRIMARY KEY (voice_id, book_chapter)
    ) WITHOUT ROWID;
    ```
    *   2,378 rows total (~40 KB across both voices).
*   **`DatabaseHelper` (`flutter_app/lib/infrastructure/database.dart`):**
    *   Bump `_databaseVersion` from `37` to `38`.
    *   Update `getChapterTimings(int voiceId, int bookId, int chapter)` and `getAudioChapterSizes(int voiceId)` (memoized per `voiceId` in `Map<int, Map<int, int>>`).

#### 4.3 Vendored Timing & Size Datasets (`database_builder/`)
*   Create a small Dart import CLI (`database_builder/bin/import_kokoro_audio.dart`) that reads `/Users/suragch/Dev/ethnosdev/public_domain/bsb-audio/output/{af_bella,am_liam}` and generates compact, git-committed files under per-voice folders in `database_builder/audio_timings/`:
    *   `afbella/timings.tsv` & `amliam/timings.tsv` — headerless 3-column TSV (`reference\tstart_ms\tend_ms`, 31,086 rows each, ~650 KB each).
    *   `afbella/sizes.tsv` & `amliam/sizes.tsv` — headerless 2-column TSV (`book_chapter\tsize_bytes`, 1,189 rows each, ~16 KB each).
    *   Also verifies every `.opus` file has `OpusHead.output_gain == 0` during import.
*   Keep `database_builder/audio_timings/hays/` and `souer/` archived in git.
*   Update `audio_timings_table.dart` and `audio_chapter_sizes_table.dart` to ingest both voices (`afbella`, `amliam`) with full validation:
    *   Exact 1-to-1 coverage against all 31,086 distinct verses in `bible` for **each** voice.
    *   Strictly increasing verse numbers within each chapter, `0 <= startMs < endMs`, and **non-overlapping** boundaries (`startMs >= prevEndMs`, replacing the legacy Barry Hays `<= 1 ms` contiguity rule).
    *   Exact 1,189-chapter size parity for **each** voice (`size_bytes > 0`).

### 5. Voice-Aware URL Resolver, Storage, Download Service & Pre-Download

*   **`AudioUrlResolver` (`audio_url_resolver.dart`):**
    *   `defaultBaseUrl = 'https://bsb.ethnos.dev/audio/'`.
    *   `getChapterStem(int bookId, int chapter)` → `'${bookId.toString().padLeft(2, '0')}_${bookIdToAbbreviationMap[bookId]}_${chapter.toString().padLeft(3, '0')}'` (e.g., `01_GEN_001`, `13_1CH_001`, `56_TIT_001`).
    *   `getRemoteChapterFileName(bookId, chapter)` → `'$stem.opus'`.
    *   `getLocalChapterFileName(bookId, chapter, {required bool isApplePlatform})` → `'$stem.caf'` on Apple, `'$stem.opus'` on Android.
    *   `getChapterUrl(AudioVoice voice, int bookId, int chapter)` → `'$cleanBase${voice.id}/$stem.opus'`.
*   **`AudioDownloadService` (`audio_download_service.dart`):**
    *   Directories: `<AppSupport>/audio/afbella/` and `<AppSupport>/audio/amliam/` under `<AppSupport>/audio/` (inheriting existing iOS/macOS `NSURLIsExcludedFromBackupKey` and Android backup exclusion rules with zero native changes).
    *   `_allowedContentTypes = {'audio/opus', 'audio/ogg', 'application/ogg', 'application/octet-stream'}`.
    *   Filename regexes: `^(\d{2})_([A-Z0-9]{3})_(\d{3})\.(opus|caf)$` (restricted to the platform's expected local extension) plus `.opus.part` / `.caf.part` sweeping during `ensureIndexed()`.
    *   In-flight key becomes `(AudioVoice, int bookId, int chapter)` so concurrent downloads of the same chapter across different voices never collide.
    *   `AudioStorageSnapshot` stores `Map<AudioVoice, Map<int, Map<int, int>>> downloadedBytesByVoice` with helpers: `totalDownloadedBytes`, `voiceDownloadedBytes(voice)`, `bookDownloadedBytes(voice, bookId)`, `bookDownloadedChapterCount(voice, bookId)`, `isChapterIndexed(voice, bookId, chapter)`.
    *   `AudioDeleteScope` includes `AudioVoice? voice` (`chapter(voice, bookId, chapter)`, `book(voice, bookId)`, `voice(voice)`, `all()`), ensuring deleting a chapter/book/all for one voice never cancels or stops active playback of the other voice.
    *   In `_performDownload(voice, bookId, chapter, entry)`:
        1.  Stream HTTPS GET to `<voiceDir>/<stem>.opus.part` (15 s connect, 30 s stall, `followRedirects = false`, `Content-Length` check, `ENOSPC` mapping).
        2.  **Android:** `await Isolate.run(() => validateOggOpusFile(opusPartPath))`, re-check cancellation, atomically rename to `<stem>.opus`.
        3.  **iOS / macOS:** `await Isolate.run(() => remuxOggOpusFileToCaf(opusPartPath, cafPartPath))`, delete `<stem>.opus.part`, re-check cancellation (if cancelled, delete `<stem>.caf.part`), atomically rename `<stem>.caf.part` to `<stem>.caf`, and record `cafFile.length()`.
        4.  Map `OggOpusFormatException` to `AudioDownloadErrorKind.corruptResponse` and delete both `.part` files on error/cancel.
*   **`AudioPreDownloadScheduler`:** Accepts `AudioVoice voice` and calls `_downloadService.preDownloadChapter(voice, nextBookId, nextChapter)`.

### 6. Voice Preview Player, First-Play Picker & Voice Switching UX

#### 6.1 Bundled Sample Clips & `AudioVoicePreviewPlayer`
*   Generate two tiny Ogg Opus clips clipped cleanly from Genesis 1:1 (*"In the beginning God created the heavens and the earth."*) of `01_GEN_001.opus` for `af_bella` and `am_liam` (~3.5 s, ~7 KB each) and bundle them as:
    *   `flutter_app/assets/audio/sample_afbella.opus`
    *   `flutter_app/assets/audio/sample_amliam.opus`
*   Create a small, self-contained `AudioVoicePreviewPlayer` (`flutter_app/lib/infrastructure/audio/audio_voice_preview_player.dart`) using its own ephemeral `AudioPlayer`:
    *   On first preview of a voice, extracts the ~7 KB asset into `<TemporaryDirectory>/bsb_voice_preview/` (raw `.opus` on Android; remuxed via `remuxOggOpusToCaf` to `.caf` on iOS/macOS, taking <1 ms for 7 KB—reusing our exact remuxer!).
    *   Exposes `ValueNotifier<AudioVoice?> playingVoiceNotifier` so the UI shows a live play/stop icon per voice.
    *   Tapping Preview on a voice stops any currently playing preview (and pauses main `BsbAudioHandler` playback if currently playing so voices never overlap), plays the selected clip, and resets `playingVoiceNotifier` on completion.
    *   Automatically stops & disposes when the chooser dialog/sheet closes.

#### 6.2 Reusable `AudioVoicePicker` Dialog / Sheet (`flutter_app/lib/ui/audio/audio_voice_picker.dart`)
*   **First-Play Mode (`showFirstPlayVoiceDialog`):**
    *   Title: **`Choose Audio Voice`**
    *   Two clean selectable option rows (**Female** and **Male**), each with a radio indicator and a trailing **Preview** icon button (`Icons.volume_up_outlined` / `Icons.stop_circle_outlined`) that plays/stops *"In the beginning God created the heavens and the earth."*
    *   Subtitle/footer text: *"Audio chapters are downloaded to your device for offline listening. You can change voices or manage downloads anytime in Settings."*
    *   Actions: **`Cancel`** and **`Download & Play`** (enabled once a voice is selected, or pre-select `Female` so it's 1 tap if desired—defaulting with neither selected until tapped encourages an explicit choice while still being 2 quick taps).
    *   Replaces `_confirmFirstAudioDownload()` in `home.dart` and `_ensureFirstDownloadConfirmed()` in `AudioPlaybackManager`.
*   **Switch-Voice Mode (`showVoicePickerSheet`):**
    *   Used by both the **expanded audio player sheet** and **Settings → Audio → Audio Voice**.
    *   Modal bottom sheet (matching `_showSpeedPicker` / `_showRepeatPicker` styling) listing **Female** and **Male** with current selection checked and a trailing **Preview** button on each row.
    *   Tapping a voice row selects it, stops any preview, persists the voice, and closes the sheet.

#### 6.3 Playback Handler, Manager & Live Voice Switching
*   **`UserSettings` (`user_settings.dart`):**
    *   Add `_audioVoiceKey = 'audioVoice'` (`AudioVoice? get audioVoice` / `Future<void> setAudioVoice(AudioVoice voice)`). Returns `null` until the user explicitly chooses a voice.
    *   Update `migrateAudioNarratorIfNeeded()`: if `audioNarratorVersion != 'kokoro'`, clear `lastAudioBookId`, `lastAudioChapter`, `lastAudioPositionMs`, and set `audioNarratorVersion = 'kokoro'`.
*   **`AudioPlaybackManager` (`audio_playback_manager.dart`):**
    *   Add `ValueNotifier<AudioVoice?> voiceNotifier` initialized from `UserSettings.audioVoice`.
    *   Replace `confirmFirstDownload` callback with `Future<AudioVoice?> Function()? selectFirstVoice`.
    *   In `_ensureVoiceSelected()`: if `voiceNotifier.value != null`, return it immediately; otherwise await `selectFirstVoice` (guarded by `_pendingVoiceSelection` against concurrent taps), save via `setVoice(chosen, reloadIfLoaded: false)`, and return it. (Every play entry point—`playOrToggleChapter`, `playFromVerse`, `playSelection`, `play`, `setPlayContext(range)`—already calls this gate!)
    *   Add `Future<void> setVoice(AudioVoice voice, {bool reloadIfLoaded = true})`:
        1.  If `voice == voiceNotifier.value`, no-op.
        2.  Update `voiceNotifier.value = voice`, persist to `UserSettings.setAudioVoice(voice)`, and update `audioHandler.setVoice(voice)`.
        3.  If `reloadIfLoaded && audioHandler.hasLoadedSource && currentBookId != null && currentChapter != null`:
            *   Capture `bookId`, `chapter`, `currentVerse` (null if during intro), `wasPlaying = audioHandler.player.playing || audioHandler.isInVersePause`, and current context/range/lockedVerse.
            *   Call `audioHandler.reloadCurrentChapterForVoice(voice, targetVerse: currentVerse, autoPlay: wasPlaying)` — which fetches/remuxes the chapter in the new voice if not yet downloaded, loads the new voice's timings from `database.db`, seeks to `targetVerse`'s `start` (or `Duration.zero`), and resumes if `wasPlaying` (or stays paused at that verse otherwise).
            *   If download fails (e.g. offline), surface via `_handlePlaybackError(e)` without losing the voice preference.
*   **`BsbAudioHandler` (`bsb_audio_handler.dart`):**
    *   Track `AudioVoice _voice` (passed from `AudioPlaybackManager` / `UserSettings`, defaulting to `AudioVoice.female` if headless).
    *   Remove MP3-specific `androidExtractorOptions` in `_prepareChapterInPlayer`, keeping `DarwinAssetOptions(preferPreciseDurationAndTiming: true)`.
    *   Pass `_voice` to `_downloadService`, `_loadTimings(_voice.dbId, bookId, chapter)`, `_preDownloadScheduler`, and `MediaItem.artist` (e.g., `'Berean Standard Bible (Female)'` / `'Berean Standard Bible (Male)'`).
    *   Update `isScopeActive(AudioDeleteScope scope)` to check `scope.matches(_voice, _currentBookId!, _currentChapter!)`.
*   **Expanded Player Sheet (`audio_player_modal_sheet.dart`):**
    *   Add a voice `OutlinedButton` chip (`key: ValueKey('audio_voice_chip')`) in the bottom `Wrap` alongside Repeat and Context showing the active voice label (`Female` / `Male`) with a subtle voice/person icon; tapping opens `showVoicePickerSheet`.
*   **Settings & Audio Downloads (`settings_page.dart`, `audio_manager_page.dart`, `book_audio_page.dart`, `audio_download_dialog.dart`):**
    *   `SettingsPage`: Under the `Audio` section, add an **`Audio Voice`** `ListTile` (subtitle: `Female`, `Male`, or `Not selected`; tapping opens `showVoicePickerSheet`) above **`Audio Downloads`** (subtitle: combined `totalDownloadedBytes` across both voices).
    *   `AudioManagerPage`:
        *   Header displays *"Public-domain AI narration (Kokoro)"*, a `SegmentedButton<AudioVoice>` (`Female` / `Male`, defaulting to `userSettings.audioVoice ?? AudioVoice.female`), storage used for the displayed voice (with combined total if both voices have downloads), and `Delete All` scoped to the displayed voice (confirmation dialog names the voice, e.g., *"Delete all Female audio (124 MB)?"*).
        *   Loads `_bundledSizes` per voice via `dbHelper.getAudioChapterSizes(selectedVoice.dbId)` so book sizes accurately reflect Female (~548 MB total) vs Male (~500 MB total).
        *   Passes `voice: selectedVoice` to `AudioDownloadDialog.showBook` and `BookAudioPage`.
    *   `BookAudioPage` & `AudioDownloadDialog`: Accept `required AudioVoice voice` and route all download/delete/size lookups through that voice.

## Alternatives Considered

### Alternative A: Dual-Hosted Containers (`.opus` + `.caf` on Server)
*   **Pros:** Zero remuxing code in the app.
*   **Cons:** Doubles hosted files across two voices (4,756 files instead of 2,378), complicates `public_domain/bsb-audio` releases and R2 uploads, and diverges per-chapter size metadata across platforms.
*   **Reason for Rejection:** A ~300-line pure-Dart Ogg→CAF remuxer keeps hosting strictly single-file per chapter per voice.

### Alternative B: xHE-AAC (`usac`) in `.mp4` (Android `minSdk = 28`)
*   **Pros:** Single container natively supported on Android 9+ and Apple.
*   **Cons:** Drops API 24–27 Android users, uses a patent-encumbered codec, and requires re-encoding the already published public-domain Opus corpus.
*   **Reason for Rejection:** Opus + pure-Dart Ogg→CAF keeps `minSdk = 24` and uses the already-published CC0 Opus corpus directly.

### Alternative C: HE-AAC v1 (`aach`) in `.m4a` (24–32 kbps)
*   **Pros:** Single container natively supported across all targets with zero remuxer.
*   **Cons:** 50–100% larger than 16 kbps Opus, lower speech quality below 28 kbps, patent-encumbered, and requires re-encoding.
*   **Reason for Rejection:** Retained solely as the **low-risk fallback plan** if the Phase 0 iOS/macOS Opus-in-CAF hardware spike uncovers an unresolvable `AVPlayer` bug.

### Alternative D: Single Downloaded Voice at a Time (Delete on Switch)
*   **Pros:** Simpler `AudioManagerPage` without a voice switcher; lower max disk usage.
*   **Cons:** Destructive UX if a user casually compares voices or switches voices temporarily after downloading books.
*   **Reason for Rejection:** Independent voice directories (`audio/afbella/`, `audio/amliam/`) with a segmented selector in Audio Downloads is clean, non-destructive, and gives users full storage control.

### Alternative E: Stream Voice Previews from Cloudflare
*   **Pros:** Zero asset bytes in app binary.
*   **Cons:** Adds CDN files, introduces network delay/spinner in the first-play picker, and fails when offline.
*   **Reason for Rejection:** Bundling two 3.5 s Genesis 1:1 Opus clips adds only **~14 KB** total to the app and makes voice preview instantaneous and 100% offline-capable.

### Alternative F: Downloadable Per-Voice Timing Packs Instead of Bundling in `database.db`
*   **Pros:** App binary does not grow when adding new voices; could support server-driven voice catalogs without an app release.
*   **Cons:** Adds download/caching/versioning/retry complexity, introduces a failure mode where audio cannot sync if timing pack fetch fails, and prevents showing pre-download book sizes offline before downloading a voice's metadata.
*   **Reason for Rejection:** With `voice_id INTEGER` + `WITHOUT ROWID`, each voice adds only ~560 KB to `database.db` (~220 KB compressed in store downloads)—meaning even 4–6 voices (e.g., adding British English) stays tiny (~0.9–1.3 MB compressed). Because `BsbAudioHandler` abstracts timings via `ChapterTimingsLoader`, switching to downloadable timing packs later remains a localized change if the catalog ever exceeds ~10 voices.

## Risks & Mitigations

*   **`AVPlayer` quirks with Opus-in-CAF seeking or variable speed (`0.75x–2.0x`) on older iOS/macOS:**
    *   *Mitigation:* Phase 0 is a hard hardware Go/No-Go gate testing `OggOpusToCafRemuxer` output directly inside `BsbAudioHandler` on real iOS and macOS devices before wiring the rest of the app.
*   **Inter-verse silence gaps in Kokoro timings causing unexpected highlight/repeat/pause behavior:**
    *   *Mitigation:* Verified `BsbAudioHandler._onVerseEnded` + boundary guard logic against gaps up to 1.03 s; add explicit unit tests covering gaps for continuous playback, Repeat Verse, Repeat Range, and Pause After Verse, and verify manually in Phase 0.
*   **Preview audio overlapping main playback or leaking an `AudioPlayer`:**
    *   *Mitigation:* `AudioVoicePreviewPlayer` pauses `BsbAudioHandler` before previewing, stops any prior preview before starting the next, and disposes its `AudioPlayer` cleanly when the picker closes.
*   **Concurrent voice switch while a chapter download is already in flight:**
    *   *Mitigation:* `BsbAudioHandler`'s `_loadGeneration` + `_activeDownloadToken` cancels the previous voice's in-flight chapter download before starting the new voice's download.
*   **Peak disk & memory usage during download + remux on Apple:**
    *   *Mitigation:* Even Psalm 119 (~14 min) is ~1.7 MB at 16 kbps; transient `.opus.part` + `.caf.part` requires <4 MB temporary disk space and <10 MB isolate memory, cleaned up immediately in `finally`.

## Non-Functional Requirements

*   **Zero New Dependencies:** `OggOpusToCafRemuxer` uses only `dart:io`, `dart:isolate`, and `dart:typed_data`.
*   **Minimal Binary Impact:** +~14 KB for the two bundled Genesis 1:1 preview clips; +~560 KB per additional voice in `database.db` (~220 KB compressed in store binaries) using `voice_id INTEGER` + `WITHOUT ROWID`.
*   **Remux Latency:** Average 3–4 min chapter (~450–600 KB) remuxes in **<20 ms** off the UI isolate (`Isolate.run`); ~7 KB preview clip remuxes in **<1 ms**.
*   **Privacy & Offline Reliability:** Unauthenticated HTTPS GET requests for static `.opus` files only; zero telemetry; all downloaded `.opus` / `.caf` files stay permanently in backup-excluded `<AppSupport>/audio/{afbella,amliam}/` until deleted by the user.
*   **Backward-Safe Upgrade:** Bumping `DatabaseHelper._databaseVersion` (`37` → `38`) replaces only read-only `database.db` and never touches `annotations.db`.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is split into six phases (Phase 0 through Phase 5). **Phase 0 is a hard hardware Go/No-Go gate** before wiring full multi-voice database and UI changes.

### Phase 0: `OggOpusToCafRemuxer` Prototype & Hardware Playback Spike (Go/No-Go Gate)

1.  Verify Cloudflare CDN headers (`HTTP 200`, `Content-Length`, `Content-Type`, no redirects) on `https://bsb.ethnos.dev/audio/afbella/01_GEN_001.opus` and `https://bsb.ethnos.dev/audio/amliam/13_1CH_001.opus`.
2.  Implement `flutter_app/lib/infrastructure/audio/ogg_opus_to_caf.dart` and `flutter_app/test/ogg_opus_to_caf_test.dart`:
    *   `OggOpusFormatException`, `remuxOggOpusToCaf(Uint8List)`, `validateOggOpus(Uint8List)`, `validateOggOpusFile(String)`, `remuxOggOpusFileToCaf(String, String)`.
    *   Unit tests for single-page/multi-page packets, >255-byte lacing, mono & stereo `chan`, `pakt` varints (`<128`, `128`, `>=16384`), constant & variable `mFramesPerPacket`, and corrupt/CRC/chained-stream rejection.
    *   Verify remuxed real `01_GEN_001.opus` and `13_1CH_001.opus` with macOS `afinfo` and `afconvert -f WAVE` (exact sample counts, `mPrimingFrames == 312`, `mRemainderFrames`, zero decode errors).
3.  Run a real-device spike loading `01_GEN_001.opus` (Android) and its remuxed `.caf` (iOS + macOS) through `BsbAudioHandler`:
    *   Verify exact duration, verse seeking across Verse 1 / mid-chapter / final verse, natural inter-verse gap handling, Repeat Verse (50 ms loop), Pause After Verse with screen locked, and `0.75x`–`2.0x` speed stability.

*   **Phase 0 Checkpoint:** Go/No-Go sign-off on iOS/macOS `.caf` and Android `.opus` playback parity, plus `cd flutter_app && flutter analyze && flutter test test/ogg_opus_to_caf_test.dart`.

---

### Phase 1: Corpus Import, Compact Timing/Size TSVs & DB v38 (`database_builder`)

#### 1. `database_builder/bin/import_kokoro_audio.dart` (Create)
*   Reads `/Users/suragch/Dev/ethnosdev/public_domain/bsb-audio/output/{af_bella,am_liam}`.
*   Validates `OpusHead.output_gain == 0` on all 2,378 `.opus` files.
*   Writes compact vendored TSVs under per-voice folders in `database_builder/audio_timings/`:
    *   `afbella/timings.tsv`, `amliam/timings.tsv` (`reference\tstart_ms\tend_ms`, `type == 'verse'` rows only)
    *   `afbella/sizes.tsv`, `amliam/sizes.tsv` (`book_chapter\tsize_bytes`)
*   Leaves `audio_timings/hays/` and `audio_timings/souer/` archived in git.

#### 2. `database_builder/lib/src/schema.dart`, `database_helper.dart`, `audio_timings_table.dart`, `audio_chapter_sizes_table.dart`, `create_database.dart` (Modify)
*   Update `audio_timings` to `PRIMARY KEY (voice_id, reference)) WITHOUT ROWID` and `audio_chapter_sizes` to `PRIMARY KEY (voice_id, book_chapter)) WITHOUT ROWID` (`voice_id INTEGER`: `1 = afbella`, `2 = amliam`).
*   Update `audio_timings_table.dart` to ingest `afbella/timings.tsv` and `amliam/timings.tsv`, validating exact 31,086-verse 1-to-1 DB coverage per voice, strictly increasing verses, `0 <= startMs < endMs`, and non-overlapping boundaries (`startMs >= prevEndMs`).
*   Update `audio_chapter_sizes_table.dart` to ingest `afbella/sizes.tsv` and `amliam/sizes.tsv`, validating exact 1,189-chapter parity per voice (`sizeBytes > 0`).
*   Rebuild `database.db` (`cd database_builder && dart run bin/main.dart`) and copy to `flutter_app/assets/database/database.db`.

#### 3. `database_builder/test/` (Modify)
*   Update builder tests for dual-voice `audio_timings` and `audio_chapter_sizes` schemas, non-overlapping timing validation, and both voices' parity checks.

*   **Phase 1 Checkpoint:** `cd database_builder && dart test && dart run bin/main.dart`.

---

### Phase 2: Voice Preview Assets & Core Audio Infrastructure (`flutter_app`)

#### 4. `flutter_app/assets/audio/sample_afbella.opus`, `sample_amliam.opus` & `pubspec.yaml` (Create / Modify)
*   Slice Genesis 1:1 (*"In the beginning God created the heavens and the earth."*) from each voice's `01_GEN_001.opus` (or source WAV → 16 kbps mono Opus with `output_gain == 0`, ~7 KB each) and register both assets in `pubspec.yaml`.

#### 5. `flutter_app/lib/infrastructure/audio/audio_models.dart` (Modify)
*   Add `AudioVoice` enum (`female` → `id: 'afbella'`, `dbId: 1`; `male` → `id: 'amliam'`, `dbId: 2`).
*   Update `AudioDeleteScope` to include `AudioVoice? voice` (`chapter`, `book`, `voice`, `all`).
*   Update `AudioStorageSnapshot` to store `downloadedBytesByVoice` with per-voice and combined helpers.

#### 6. `flutter_app/lib/infrastructure/database.dart` & `user_settings.dart` (Modify)
*   Increment `DatabaseHelper._databaseVersion` from `37` to `38`.
*   Update `getChapterTimings(int voiceId, int bookId, int chapter)` and `getAudioChapterSizes(int voiceId)` (per-voice cache).
*   Add `audioVoice` getter/setter (`'audioVoice'`) to `UserSettings`, and update `migrateAudioNarratorIfNeeded()` to migrate to `'kokoro'` (clearing Bob Souer resume coordinates once).

#### 7. `flutter_app/lib/infrastructure/audio/audio_url_resolver.dart` (Modify)
*   Set `defaultBaseUrl = 'https://bsb.ethnos.dev/audio/'`.
*   Switch filename format to `{book:02d}_{USFM}_{chapter:03d}` using `bookIdToAbbreviationMap` (including `56_TIT_001`).
*   Add `getRemoteChapterFileName`, `getLocalChapterFileName(..., isApplePlatform:)`, and voice-aware `getChapterUrl(AudioVoice, bookId, chapter)`.

#### 8. `flutter_app/lib/infrastructure/audio/audio_download_service.dart` & `audio_pre_download_scheduler.dart` (Modify)
*   Store files under `<AppSupport>/audio/{voice.id}/`.
*   Index both voices in `ensureIndexed()`, sweep orphaned `.opus.part` / `.caf.part` files, and key `_inFlight` on `(AudioVoice, bookId, chapter)`.
*   Update `_allowedContentTypes` to Opus/Ogg MIME types and integrate `validateOggOpusFile` (Android) / `remuxOggOpusFileToCaf` (Apple) in `Isolate.run` with cancel checks and `OggOpusFormatException` → `corruptResponse` mapping.
*   Update `deleteChapter`, `deleteBook`, `deleteVoice`, `deleteAll`, `downloadChapter`, `downloadBook`, `preDownloadChapter`, and `AudioPreDownloadScheduler` to take `AudioVoice`.

#### 9. `flutter_app/test/audio_url_resolver_test.dart` & `audio_download_service_test.dart` (Modify)
*   Test `01_GEN_001` / `13_1CH_001` / `56_TIT_001` URL resolution per voice, Android `.opus` path, Apple `.opus` → `.caf` remux path, corrupt payload rejection, multi-voice independent indexing & scoped deletion, and cancellation cleanup.

*   **Phase 2 Checkpoint:** `cd flutter_app && flutter analyze && flutter test test/audio_url_resolver_test.dart test/audio_download_service_test.dart`.

---

### Phase 3: Playback Handler, Manager & Voice Preview Player

#### 10. `flutter_app/lib/infrastructure/audio/audio_voice_preview_player.dart` (Create)
*   Lightweight preview player for `sample_afbella.opus` and `sample_amliam.opus` (remuxing to temp `.caf` once on Apple, raw `.opus` on Android), exposing `ValueNotifier<AudioVoice?> playingVoiceNotifier`, pausing main playback on preview, and cleanly stopping/disposing on close.

#### 11. `flutter_app/lib/infrastructure/audio/bsb_audio_handler.dart` (Modify)
*   Add active `AudioVoice` state, `setVoice(AudioVoice)`, and `reloadCurrentChapterForVoice(AudioVoice, {int? targetVerse, required bool autoPlay})`.
*   Remove MP3-specific `androidExtractorOptions` (keeping `DarwinAssetOptions(preferPreciseDurationAndTiming: true)`).
*   Pass active voice to `_downloadService`, `getChapterTimings`, `_preDownloadScheduler`, `MediaItem.artist`, and `isScopeActive`.

#### 12. `flutter_app/lib/infrastructure/audio/audio_playback_manager.dart` (Modify)
*   Add `ValueNotifier<AudioVoice?> voiceNotifier`, replace `confirmFirstDownload` with `selectFirstVoice`, wire `_ensureVoiceSelected()` across all play entry points, and implement `setVoice(AudioVoice)` with live chapter/verse reload when loaded.

#### 13. `flutter_app/test/bsb_audio_handler_test.dart` & `audio_playback_manager_test.dart` (Modify)
*   Add tests for first-play voice prompt gate, switching voices mid-playback (at current verse, preserving play/pause state), voice-scoped delete safety, and non-contiguous Kokoro inter-verse silence gaps (continuous play, Repeat Verse, Pause After Verse).

*   **Phase 3 Checkpoint:** `cd flutter_app && flutter analyze && flutter test test/bsb_audio_handler_test.dart test/audio_playback_manager_test.dart`.

---

### Phase 4: Voice Picker UI, Player Sheet Chip & Settings / Audio Downloads UI

#### 14. `flutter_app/lib/ui/audio/audio_voice_picker.dart` (Create)
*   `showFirstPlayVoiceDialog(BuildContext, {AudioPlaybackManager?})`: combined **"Choose Audio Voice"** dialog with Female/Male selection, instant Preview play/stop buttons, offline download note, `Cancel`, and `Download & Play`.
*   `showVoicePickerSheet(BuildContext, {required AudioVoice? currentVoice, required ValueChanged<AudioVoice> onSelected, AudioPlaybackManager?})`: modal bottom sheet with Female/Male radio options + Preview buttons.

#### 15. `flutter_app/lib/ui/home/home.dart` & `flutter_app/lib/ui/audio/audio_player_modal_sheet.dart` (Modify)
*   Replace `_confirmFirstAudioDownload` in `home.dart` with `selectFirstVoice` opening `showFirstPlayVoiceDialog`.
*   Add voice chip (`key: ValueKey('audio_voice_chip')`) in `AudioPlayerModalSheet`'s bottom action chip `Wrap` alongside Repeat and Context, opening `showVoicePickerSheet` and calling `manager.setVoice(voice)`.

#### 16. `flutter_app/lib/ui/settings/settings_page.dart`, `audio_manager_page.dart`, `book_audio_page.dart`, `audio_download_dialog.dart` (Modify)
*   `SettingsPage`: Add `Audio Voice` tile (opening `showVoicePickerSheet`) above `Audio Downloads` (showing total downloaded bytes across both voices).
*   `AudioManagerPage`: Update attribution copy to *"Public-domain AI narration (Kokoro)"*, add `SegmentedButton<AudioVoice>` (`Female` / `Male`), display voice-specific storage & per-book sizes, and scope `Delete All` / book downloads to the displayed voice.
*   `BookAudioPage` & `AudioDownloadDialog`: Thread `AudioVoice` through all chapter/book download and delete calls.

#### 17. Widget Tests (`audio_voice_picker_test.dart`, `audio_manager_page_test.dart`, `audio_player_modal_sheet_test.dart`) (Create / Modify)
*   Verify first-play voice dialog (preview toggle, cancel, confirm), player sheet voice chip, Settings voice tile, and Audio Downloads `Female` / `Male` segmented switching & independent storage display.

*   **Phase 4 Checkpoint:** `cd flutter_app && flutter analyze && flutter test`.

---

### Phase 5: Real-Device Verification Matrix

*   **Automated Gates:** All `database_builder` and `flutter_app` tests pass with zero external network calls (`dart test`, `dart run bin/main.dart`, `flutter analyze`, `flutter test`).
*   **Manual Real-Device Matrix (Android API 24+, iOS 15+, macOS 12+):**
    1.  **First-Play & Preview:** Fresh install (and upgrade from Bob Souer) → tap Play → verify **"Choose Audio Voice"** dialog appears, both Preview buttons play *"In the beginning God created the heavens and the earth."* instantly (including in Airplane Mode), Cancel does not download, and selecting a voice downloads and plays immediately.
    2.  **Download + Remux + Offline Playback:** Download Genesis 1 and Psalm 119 in both voices on Android, iOS, and macOS. Confirm single `.opus` request per chapter, <20 ms remux on Apple, and instant offline playback in Airplane Mode.
    3.  **Live Voice Switching:** Switch Female ↔ Male from both the expanded player sheet and Settings while playing and while paused; verify seamless reload at the current verse and that neither voice's downloaded files are deleted.
    4.  **All Playback Features:** Verify live verse highlighting + auto-scroll, Play from Verse, Passage Range playback, Prev/Next verse, Repeat Verse / Repeat Range tight loops, Pause After Verse with screen locked (across Kokoro's inter-verse gaps), near-end pre-download, and speeds `0.75x`–`2.0x`.
    5.  **Multi-Voice Storage & Delete Invariants:** In `Settings → Audio Downloads`, toggle `Female` / `Male`, cancel mid-book download, delete active chapter (player stops), delete same chapter in the *inactive* voice (player keeps playing!), and `Delete All` for one voice (other voice untouched); confirm zero leftover `.opus.part` or `.caf.part` files and `<AppSupport>/audio/` backup exclusion intact.
    6.  **Loudness Parity:** Compare the same chapter side-by-side on Android and iOS to confirm `-16 LUFS` / `output_gain == 0` parity.
