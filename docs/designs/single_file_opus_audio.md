# Single-File Opus Audio Architecture (Kokoro Narration & Pure-Dart Ogg-to-CAF Remuxing)

*   **Author:** suragch
*   **Status:** Proposed
*   **Date:** 2026-12-14

--------------------------------------------------------------------------------

## Overview

This design migrates the Berean Standard Bible (BSB) app's offline chapter audio from ~4.05 GB of ~105 kbps Barry Hays MP3 files to a **single-file Opus** distribution generated from lossless 24 kHz mono Kokoro TTS masters (`/Users/suragch/Dev/ethnosdev/public_domain/bsb-audio`), reducing full-Bible audio size by **77%–85%** (~616 MB at 16 kbps or ~924 MB at 24 kbps across all 1,189 chapters) while preserving all existing audio features across Android, iOS (15.0+), and macOS (12.0+).

To avoid hosting or downloading multiple audio formats per chapter, bumping Android `minSdk` to 28, or replacing `just_audio` with a bundled C/FFmpeg player, the server hosts **one standard Ogg Opus (`.opus`) file per chapter**. Android plays downloaded `.opus` files natively via Media3 `OggExtractor` + `MediaCodec`. On iOS and macOS—where `AVPlayer` natively decodes Opus (`kAudioFormatOpus`) inside Apple's Core Audio Format (`.caf`) container but does not demux Ogg containers across iOS 15–18 / macOS 12–15—a small, zero-dependency pure-Dart remuxer losslessly re-wraps the compressed Opus packets into a spec-compliant `.caf` file (with a complete `pakt` seek table) immediately after download before committing the file atomically to disk.

## The Problem

1.  **Prohibitive full-Bible storage and download size:** The current Barry Hays MP3 set totals **4.05 GB** (~85.6 hours, ~105.3 kbps average, ~3.4 MB/chapter), which discourages multi-book downloads, prevents whole-Bible or whole-Testament downloads, and increases server egress and low-storage failures.
2.  **Cross-platform Opus container incompatibility under `just_audio`:** Both Android and Apple ship OS-native Opus decoders, but their native media frameworks (`Media3 ExoPlayer 1.4.1` on Android; `AVPlayer` on iOS 15+ / macOS 12+) do not share a reliable common Opus container across the app's deployment targets:
    *   `.opus` / `.ogg` plays natively on Android but fails in Apple `AVPlayer`.
    *   `.caf` plays natively in Apple `AVPlayer` but has no extractor in Media3.
    *   Opus in `.mp4` / `.m4a` fails on older iOS 15–16 / macOS 12–13 `AVPlayer` targets and hits Media3 1.4.1's `Mp4Extractor` `dOps` big-endian `PreSkip` bug (`#3431`, dropping ~299 ms of initial audio and desynchronizing verse timings).
3.  **Single-file distribution requirement:** Maintaining and serving two different encoded/containerized file sets increases hosting complexity, splits `public_domain/bsb-audio` releases, and diverges per-chapter size metadata.
4.  **Transition to public-domain Kokoro narration:** Regenerating the BSB audio corpus with Kokoro TTS (`public_domain/bsb-audio`) produces clean 24 kHz mono lossless PCM masters and exact verse boundaries, requiring a coordinated upgrade of audio URLs, bundled timings, chapter sizes, attribution copy, and cleanup of previously downloaded Barry Hays `.mp3` files.

## Goals

*   Host **one single `.opus` (Ogg Opus) file per chapter** (~616 MB full Bible at 16 kbps, or ~924 MB at 24 kbps) as an open, royalty-free RFC 6716 / RFC 7845 public-domain audio set.
*   Keep `just_audio`, `audio_service`, `audio_session`, and Android `minSdk = flutter.minSdkVersion` (API 24) unchanged—zero new native dependencies, zero binary size bloat, and 0% Android device loss.
*   Play `.opus` files directly on Android via Media3 `OggExtractor` + `MediaCodec`.
*   Losslessly remux downloaded `.opus` bytes into a Core Audio Format (`.caf`) file on iOS and macOS using a pure-Dart `OggOpusToCafRemuxer` (with valid `desc`, `chan`, `pakt`, and `data` chunks) during atomic download finalization, with zero audio decoding/re-encoding.
*   Preserve every existing playback capability with full millisecond accuracy: live verse highlighting and auto-scroll, Play from Verse, Passage Range playback, Prev/Next verse stepping, Repeat Verse / Repeat Range (50 ms boundary polling), Pause After Verse (with silence keepalive), variable speed (`0.75x`–`2.0x`), near-end pre-download, offline playback, and lock-screen/notification controls.
*   Generate exact, zero-drift per-verse timings directly from the Kokoro synthesis pipeline (or validated timing exports), bundle updated timings and `.opus` byte sizes in `database.db` (DB version `36` → `37`), and migrate existing users cleanly—clearing stale Barry Hays resume positions and reclaiming orphaned `<ApplicationSupport>/audio/hays/` MP3 storage.

## Non-Goals

*   Hosting or serving dual container sets (`.opus` + `.caf`) on the CDN.
*   Replacing `just_audio` with `media_kit` (`libmpv`/FFmpeg) or writing a custom `libopus` + `AVAudioEngine` renderer.
*   Raising Android `minSdk` to API 28 (required for xHE-AAC).
*   Bundling or running Kokoro neural TTS on-device.
*   Supporting multi-narrator runtime switching between Barry Hays and Kokoro.
*   Supporting web, Windows, or Linux audio targets.

## Open Questions (Phase 0 Spike Gate)

Resolve these four questions before writing production code beyond the Phase 0 spike:

*   **Question 1 (Hardware playback spike — mandatory Go/No-Go gate):** Verify on real iOS (ideally iOS 15/16 + latest iOS), macOS (12+), and Android devices that a Kokoro chapter encoded to Ogg Opus and remuxed to `.caf` via our pure-Dart writer plays through `BsbAudioHandler` (`just_audio` 0.10.6) with:
    *   Exact `duration` matching the source WAV within ±10 ms.
    *   Zero-tolerance verse seeking (`seek(vt.start)`) across Verse 1, mid-chapter, and final verse without backward stalls or >20 ms offset.
    *   Clean `0.75x`, `1.0x`, `1.25x`, `1.5x`, `1.75x`, and `2.0x` playback with `AVAudioTimePitchAlgorithmTimeDomain` (Apple) and `SonicAudioProcessor` (Android).
    *   Clean Repeat Verse tight loops (50 ms polling) and Pause After Verse lock-screen background resume.
*   **Question 2 (Final bitrate: 16 kbps vs. 20–24 kbps):** Blind-test a full Kokoro chapter (e.g., Genesis 1 and Psalm 23) at `16 kbps`, `20 kbps`, and `24 kbps` mono across headphones and phone speakers at `0.75x`, `1.0x`, `1.5x`, and `2.0x`. Confirm whether 16 kbps (~616 MB) remains natural and non-fatiguing when time-stretched, or whether 20–24 kbps (~770–924 MB) is a better quality/size sweet spot.
*   **Question 3 (Hosting URL, attribution, and legacy MP3 migration):** Confirm the production base URL (e.g., `https://bsb.ethnos.dev/audio/kokoro/` or `/audio/bsb/`), the Settings attribution text in `AudioManagerPage`, and whether upgrading users' old `<ApplicationSupport>/audio/hays/` `.mp3` files should be deleted automatically on narrator migration (recommended, reclaiming up to 4 GB of unusable Barry Hays files whose timings no longer match `database.db`).
*   **Question 4 (Whole-Testament / Whole-Bible download UX):** Because full-Bible size drops from 4.05 GB to ~616–924 MB (and the New Testament to ~150–230 MB), decide whether to add a "Download New Testament" / "Download Whole Bible" action in a follow-up PR or keep the existing per-chapter and per-book UI for the initial rollout.

## Critical User Journeys (CUJs)

### CUJ 1: Chapter Download and Playback on Android (Direct `.opus`)

*   **Given:** An Android user (API 24+) taps Play on Genesis 1, which is not yet downloaded.
*   **When:** The download runs via `AudioDownloadService`.
*   **Then:** `BSB_01_Gen_001.opus` (~500 KB) streams to `<AppSupport>/audio/kokoro/BSB_01_Gen_001.opus.part`, passes HTTP `200`, `Content-Type`, and `Content-Length` checks, renames atomically to `BSB_01_Gen_001.opus`, and loads immediately into Media3 `ExoPlayer` with accurate duration, verse highlighting, speed control, and offline replay.

### CUJ 2: Chapter Download, Lossless Remux, and Playback on iOS / macOS (`.opus` → `.caf`)

*   **Given:** An iOS (15+) or macOS (12+) user taps Play on Genesis 1, which is not yet downloaded.
*   **When:** The download finishes streaming `BSB_01_Gen_001.opus` to `BSB_01_Gen_001.opus.part`.
*   **Then:** Before completing the download future, `AudioDownloadService` runs `OggOpusToCafRemuxer` in a background isolate (`Isolate.run`), writing `BSB_01_Gen_001.caf.part` (taking ~5–15 ms for a ~500 KB chapter), re-checks cancellation, atomically renames `.caf.part` to `BSB_01_Gen_001.caf`, deletes `.opus.part`, records on-disk bytes in `storageNotifier`, and hands `Uri.file(cafPath)` to `just_audio` (`AVPlayer`). The user sees a single seamless download and plays locally with full verse-accurate seeking, Repeat Verse, Pause After Verse, speed (`0.75x`–`2.0x`), and lock-screen controls.

### CUJ 3: Corrupt or Truncated Opus Payload Handling

*   **Given:** A captive portal or faulty mirror returns HTTP `200` with `application/octet-stream` and invalid/truncated bytes.
*   **When:** `AudioDownloadService` validates and (on Apple) remuxes the `.opus.part` file.
*   **Then:** On both platforms, lightweight Ogg/Opus header validation (valid `OggS` capture, `OpusHead` header, non-empty audio packets) rejects corrupt payloads before committing the final file, deletes all `.part` files, and surfaces `AudioDownloadErrorKind.corruptResponse` without leaving broken files on disk.

### CUJ 4: Book Download & Storage Management in `Settings -> Audio Downloads`

*   **Given:** A user opens `Settings -> Audio Downloads` on Android, iOS, or macOS.
*   **When:** They view pre-download sizes (e.g., Genesis ~25–35 MB instead of ~168 MB), download a book, cancel mid-book, or delete a chapter/book/all audio.
*   **Then:** Book downloads proceed sequentially with wake lock, progress bar, and `Retry Remaining` on interruption; cancelling aborts both HTTP transfer and any pending remux without leaving `.part` files; `Cancel -> Stop -> Delete` removes the local `.opus` (Android) or `.caf` (Apple) files cleanly while preserving `<AppSupport>/audio/` backup exclusion.

### CUJ 5: Upgrading from Barry Hays MP3s to Kokoro Opus

*   **Given:** An existing user previously downloaded Barry Hays MP3 chapters in `<AppSupport>/audio/hays/` and has a saved `lastAudioPositionMs` under DB v36.
*   **When:** The user updates to the Kokoro Opus release (DB v37).
*   **Then:** `DatabaseHelper` installs DB v37 with Kokoro verse timings and `.opus` chapter sizes (leaving `annotations.db` untouched), `UserSettings.migrateAudioNarratorIfNeeded()` resets the saved resume position once (`'hays'` → `'kokoro'`), and a one-time background cleanup removes obsolete `<AppSupport>/audio/hays/` MP3 files so users immediately recover gigabytes of dead storage.

## Technical Plan (Architecture)

### 1. Component Architecture

```text
+-----------------------------------------------------------------------------+
| Hosting (https://bsb.ethnos.dev/audio/kokoro/)                              |
|  1,189 single Ogg Opus files: BSB_01_Gen_001.opus .. BSB_66_Rev_022.opus    |
|  (~616 MB total @ 16 kbps, or ~924 MB @ 24 kbps; open RFC 6716 / RFC 7845)  |
+-------------------------------------+---------------------------------------+
                                      | HTTPS GET (single .opus file for all OS)
                                      v
+-----------------------------------------------------------------------------+
| AudioDownloadService (Single Facade)                                        |
|  - Streams to <AppSupport>/audio/kokoro/<stem>.opus.part                    |
|  - Validates HTTP 200, Content-Type, Content-Length, Ogg/Opus header        |
|                                                                             |
|  +-----------------------------+      +----------------------------------+  |
|  | Android                     |      | iOS 15+ & macOS 12+              |  |
|  |  rename(.opus.part -> .opus)|      |  Isolate.run(OggOpusToCafRemuxer)|  |
|  |                             |      |  .opus.part -> .caf.part         |  |
|  |                             |      |  re-check cancel                 |  |
|  |                             |      |  rename(.caf.part -> .caf)       |  |
|  |                             |      |  delete(.opus.part)              |  |
|  +--------------+--------------+      +----------------+-----------------+  |
+-----------------|--------------------------------------|--------------------+
                  v                                      v
+-----------------------------------------------------------------------------+
| BsbAudioHandler (just_audio 0.10.6 + audio_service)                         |
|  - Android: ProgressiveAudioSource(file://...opus) -> Media3 OggExtractor   |
|  - Apple:   ProgressiveAudioSource(file://...caf)  -> AVPlayer + pakt seek  |
|  - Unchanged: verse timings, 50ms Repeat loop, Pause After Verse, speed,    |
|    silence keepalive, pre-download scheduler, lock screen controls          |
+-----------------------------------------------------------------------------+
```

### 2. Kokoro Audio Encoding Pipeline (`public_domain/bsb-audio`)

Generating audio directly from Kokoro's lossless 24 kHz mono PCM output gives the encoder ideal source material and eliminates forced-alignment drift:

*   **Verse-by-verse synthesis and exact timing generation:**
    *   Synthesize the chapter announcement and each verse independently as 24 kHz 16-bit mono PCM.
    *   Concatenate with deterministic digital silence padding between announcement → verse 1 and between consecutive verses (e.g., 350–500 ms).
    *   Compute each verse's `start_ms` and `end_ms` directly from cumulative PCM sample counts (`(sampleIndex * 1000 / 24000).round()`), placing boundaries cleanly in the inter-verse silence (equivalent to `boundaryLeadInMs`, with zero word clipping).
    *   Export timing files in the existing `BSB_<BB>_<Abc>_<CCC>_timing.txt` format so `database_builder`'s 9-rule validator runs unchanged.
*   **Pre-encode loudness normalization:**
    *   Normalize loudness (e.g., `-16 LUFS` mono / `-1.5 dBTP` true peak) **on the PCM WAV before encoding**, and ensure `OpusHead.output_gain == 0`.
    *   *Why this matters:* Android's Ogg Opus decoder applies `OpusHead.output_gain`, whereas Apple's CAF container has no equivalent header gain field. Normalizing PCM prior to encoding with `output_gain = 0` guarantees identical playback loudness on Android, iOS, and macOS.
*   **Opus encoding parameters:**
    *   Encoder: `opusenc` (libopus) or `ffmpeg -c:a libopus`.
    *   Channels: **Mono (`1`)**.
    *   Bitrate: **16 kbps** (or **20–24 kbps** per Phase 0 Q2), **VBR** (`--vbr`).
    *   Frame duration: **20 ms** (`--framesize 20` / `-frame_duration 20`, yielding a uniform **960 samples @ 48 kHz per packet**). Uniform 20 ms packets keep CAF `pakt` tables minimal (1 varint per packet instead of 2) and give ≤20 ms seek granularity on Android.
    *   **DTX disabled** (default off): Prevents noise-floor pumping and packet-gap anomalies during inter-verse silence.
    *   **Single non-chained Ogg logical bitstream** (one serial number per file): Required by Media3's `DefaultOggSeeker` and enforced by our remuxer.
    *   Example command:
        ```bash
        ffmpeg -i BSB_01_Gen_001.wav \
          -ac 1 -c:a libopus -b:a 16k -vbr on \
          -compression_level 10 -frame_duration 20 -application audio \
          -f ogg BSB_01_Gen_001.opus
        ```
        *(Compare `-application audio` vs. `-application voip` during Phase 0 Q2; `libopus` at 16–24 kbps mono speech uses SILK/Hybrid automatically in `audio` mode while preserving full music/speech mode flexibility.)*
*   **MIME type on CDN (`bsb.ethnos.dev`):** Configure `audio/opus` or `audio/ogg` (or `application/octet-stream`), HTTP `200`, valid `Content-Length`, and no redirects.

### 3. Pure-Dart Ogg Opus → CAF Remuxer (`ogg_opus_to_caf.dart`)

The remuxer converts a single-stream Ogg Opus byte stream (RFC 3533 + RFC 7845) into a minimal, Apple-canonical Core Audio Format v1 `.caf` file (verified directly against macOS CoreAudio `afconvert` / `afinfo` decoding). It performs **zero audio decoding or re-encoding**—the exact compressed Opus packet bytes are copied verbatim into the CAF `data` chunk.

#### 3.1 Ogg Opus Demuxing (Input Validation & Packet Extraction)

1.  **Ogg page loop (RFC 3533):**
    *   Verify 4-byte capture pattern `"OggS"` (`0x4F 0x67 0x67 0x53`) and `version == 0`.
    *   Read `headerType` (flags: `0x01` continued packet, `0x02` BOS, `0x04` EOS), `granulePosition` (uint64 LE), `bitstreamSerial` (uint32 LE), `pageSequence` (uint32 LE), `pageSegments` (uint8), and the `pageSegments`-byte lacing table.
    *   Enforce **single logical bitstream**: record `bitstreamSerial` on page 0 (must have BOS flag `0x02`) and reject any subsequent page with a different serial number or unexpected second BOS (no chained Ogg streams).
    *   Verify Ogg CRC-32 (polynomial `0x04C11DB7`, direct non-reflected, initial value `0`, no final XOR) on every page so corrupted/bit-flipped downloads are caught cleanly before committing.
    *   Reassemble logical packets across segment boundaries (`segmentSize == 255` continues into the next segment; `< 255` terminates a packet; packets may span across pages when the next page has `headerType & 0x01 != 0`).
    *   Track `lastAudioGranulePosition` from the last page containing audio packets (specifically the EOS page or final non-`-1` granule position).
2.  **`OpusHead` packet (Packet 0, RFC 7845 §5.1):**
    *   Verify length `>= 19` and 8-byte signature `"OpusHead"`.
    *   Verify `version == 1`.
    *   Read `channelCount` (byte 9; require `1` or `2`), `preSkip` (bytes 10–11, uint16 LE, typically `312`), `outputGain` (bytes 16–17, int16 LE), and `channelMappingFamily` (byte 18; require `0` for mono/stereo).
3.  **`OpusTags` packet (Packet 1, RFC 7845 §5.2):**
    *   Verify 8-byte signature `"OpusTags"` and discard (metadata lives in `database.db` and `MediaItem`, not inside audio files).
4.  **Audio packets (Packets 2..N):**
    *   Require at least 1 non-empty audio packet.
    *   For each packet, inspect the RFC 6716 §3.1 TOC byte (byte 0) to determine exact decoded sample count at 48 kHz (`packetFrames = frameDurationSamples48k * frameCountInPacket`):
        *   `config = toc >> 3` (0..31) maps via a 32-entry `const List<int>` to frame duration in 48 kHz samples (`120` = 2.5 ms, `240` = 5 ms, `480` = 10 ms, `960` = 20 ms, `1920` = 40 ms, `2880` = 60 ms).
        *   `code = toc & 0x03`: `0` → 1 frame; `1` or `2` → 2 frames; `3` → `packet[1] & 0x3F` frames (validate `packet.length >= 2` and frame count `1..48`).
    *   Accumulate `totalDecodedFrames += packetFrames`, record each packet's `(byteLength, packetFrames)`, and track whether all packets share a single constant `packetFrames` (true for standard 20 ms Opus → `960`).

#### 3.2 CAF Binary Layout (Output Format)

All multi-byte integers and IEEE-754 floats in CAF are **big-endian**. No `kuki` (Magic Cookie) or `free` padding chunk is required by Apple CoreAudio for mono/stereo `kAudioFormatOpus` (verified via macOS CoreAudio decode round-trip with exact sample counts).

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

*   **Valid frames & remainder calculation (sample-accurate trimming):**
    *   `validFrames = max(0, lastAudioGranulePosition - preSkip)` (clamped to `<= totalDecodedFrames - preSkip` if a stream's EOS granule exceeds decoded frames).
    *   `remainderFrames = totalDecodedFrames - preSkip - validFrames` (clamped `>= 0`).
    *   Invariant satisfied: `preSkip + validFrames + remainderFrames == totalDecodedFrames`.
*   **CAF varint encoding:** Big-endian 7-bit groups where every byte except the last has bit 7 (`0x80`) set (e.g., `64` → `[0x40]`; `128` → `[0x81, 0x00]`). For 16–24 kbps Opus (40–80 bytes per 20 ms packet), virtually every packet entry is **1 single byte**, adding only ~50 bytes/sec (~0.4 kbps, or ~15 MB across the entire 85.6-hour Bible).
*   **Android validation reuse:** Expose a lightweight `validateOggOpus(Uint8List bytes)` (or streaming header validator) from the same module so Android also validates downloaded `.opus.part` files before committing them to disk.

### 4. Storage, Indexing, Download Service, and Upgrade Migration

*   **Storage directory & platform extension:**
    *   New narrator directory: `<ApplicationSupportDirectory>/audio/kokoro/` (under the existing `<ApplicationSupportDirectory>/audio/` parent, so existing iOS/macOS `NSURLIsExcludedFromBackupKey` and Android `backup_rules.xml` / `data_extraction_rules.xml` exclusions apply automatically with zero native platform changes).
    *   `AudioUrlResolver`:
        *   Remote URL always uses `.opus` (e.g., `https://bsb.ethnos.dev/audio/kokoro/BSB_01_Gen_001.opus`).
        *   Add `getRemoteChapterFileName(bookId, chapter)` (`BSB_01_Gen_001.opus`) and `getLocalChapterFileName(bookId, chapter, {required bool isApplePlatform})` (`BSB_01_Gen_001.caf` on iOS/macOS; `BSB_01_Gen_001.opus` on Android).
*   **`AudioDownloadService` updates ([audio_download_service.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/infrastructure/audio/audio_download_service.dart)):**
    *   Update `_allowedContentTypes` to `{'audio/opus', 'audio/ogg', 'application/ogg', 'application/octet-stream'}`.
    *   Match local files against `^BSB_(\d{2})_(\w{3})_(\d{3})\.(opus|caf)$` (restricted to the platform's expected local extension) and sweep any orphaned `.opus.part` or `.caf.part` files during lazy `ensureIndexed()` (skipping active `_inFlight` chapters).
    *   In `_performDownload`:
        1.  Stream HTTP response to `<stem>.opus.part` (same 15s connect timeout, 30s stall timeout, `followRedirects = false`, `Content-Length` check, `ENOSPC` mapping).
        2.  **Android:** Validate Ogg Opus header/packets on `<stem>.opus.part` (in `Isolate.run`), re-check cancellation, and atomically `rename()` to `<stem>.opus`.
        3.  **iOS / macOS:** Run `Isolate.run(() => remuxOggOpusFileToCaf(opusPartPath, cafPartPath))`, delete `<stem>.opus.part`, re-check cancellation (if cancelled, delete `<stem>.caf.part` and throw `cancelled`), atomically `rename()` `<stem>.caf.part` to `<stem>.caf`, and record `cafFile.length()` in `_bytesByBook`.
        4.  On any `OggOpusFormatException` (corrupt/truncated Ogg or invalid `OpusHead`), map to `AudioDownloadErrorKind.corruptResponse` and delete both `.part` files in `catch`.
    *   **Pre-download vs. on-disk size display:** `audio_chapter_sizes` in `database.db` stores the exact remote `.opus` byte sizes (shown before download). After download, `storageNotifier` reports exact on-disk file sizes (`.opus` on Android, `.caf` on Apple, which is ~2–3% larger—negligible in MB display).
*   **`BsbAudioHandler` updates ([bsb_audio_handler.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/infrastructure/audio/bsb_audio_handler.dart)):**
    *   Replace the MP3-specific `AndroidExtractorOptions` in `_prepareChapterInPlayer`:
        ```dart
        ProgressiveAudioSource(
          Uri.file(localFile.path),
          options: const ProgressiveAudioSourceOptions(
            darwinAssetOptions: DarwinAssetOptions(
              preferPreciseDurationAndTiming: true,
            ),
          ),
        )
        ```
    *   Retain `preferPreciseDurationAndTiming: true` for Apple `AVURLAsset`, retain the `<5 s` boundary jitter guard in `_onPositionUpdated` (harmless safety net), and keep all verse timing, Repeat, Pause After Verse, silence keepalive, speed, and pre-download logic unchanged.
*   **Database & User Upgrade Migration:**
    *   Bump `DatabaseHelper._databaseVersion` from `36` to `37` in [database.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/infrastructure/database.dart).
    *   Update `UserSettings.migrateAudioNarratorIfNeeded()` in [user_settings.dart](file:///Users/suragch/Dev/ethnosdev/bsb/flutter_app/lib/ui/settings/user_settings.dart) to check `audioNarratorVersion != 'kokoro'`, clear `lastAudioBookId`/`Chapter`/`PositionMs`, and store `'kokoro'`.
    *   Add a one-time, non-blocking legacy cleanup in `AudioDownloadService` (triggered lazily on first `_ensureBaseDir()` or after migration) that deletes `<ApplicationSupport>/audio/hays/` if it exists, reclaiming up to 4 GB of obsolete Barry Hays MP3s without touching `<ApplicationSupport>/audio/` backup exclusion.

## Alternatives Considered

### Alternative A: Dual-Hosted Containers (`.opus` + `.caf` on Server)
*   **Pros:** Zero remuxing code in the app; Apple downloads `.caf` created directly by `afconvert`.
*   **Cons:** Doubles hosted files (2,378 files instead of 1,189), complicates `public_domain/bsb-audio` releases and CDN uploads, and requires separate size tracking or tolerance between platforms.
*   **Reason for Rejection:** A pure-Dart Ogg→CAF remuxer is ~250–350 lines of self-contained, unit-testable binary formatting code that keeps hosting and distribution strictly single-file.

### Alternative B: xHE-AAC (`usac`) in `.mp4` (16–24 kbps) with Android `minSdk = 28`
*   **Pros:** Single `.mp4` file natively supported on Android 9+, iOS 13+, and macOS 10.15+ with no remuxer and sample-accurate MP4 seeking.
*   **Cons:** Drops ~1.5%–2.5% of active global Android devices (API 24–27, potentially higher in developing regions); patent-encumbered codec (poorer fit for `public_domain/bsb-audio`); open-source `exhale` lacks ACELP speech tools below 18 kbps, forcing reliance on macOS-only `afconvert` whose `mp4f`/`usac` boxes and DRC loudness require extra Android Media3 compatibility testing.
*   **Reason for Rejection:** Opus + pure-Dart Ogg→CAF keeps `minSdk` at API 24 and preserves a 100% open, royalty-free public-domain audio format.

### Alternative C: HE-AAC v1 (`aach`) in `.m4a` (24–32 kbps mono)
*   **Pros:** Single `.m4a` file natively supported on Android 5+, iOS 15+, and macOS 12+ with zero remuxer and sample-accurate MP4 seeking.
*   **Cons:** Larger (~924 MB–1.23 GB vs. ~616 MB at 16 kbps Opus), lower speech quality below ~28 kbps (SBR sibilance artifacts, especially on 24 kHz Kokoro input), and patent-encumbered codec.
*   **Reason for Rejection:** Retained as the **low-risk fallback plan** only if the Phase 0 iOS/macOS Opus-in-CAF hardware spike uncovers an unresolvable `AVPlayer` bug.

### Alternative D: Switch Player Engine to `media_kit` (`libmpv`/FFmpeg) or Custom `libopus` + `AVAudioEngine`
*   **Pros:** Plays `.opus` natively on every platform without remuxing.
*   **Cons:** Adds ~20–40 MB to app binaries, forces a ground-up rewrite of the 1,848-line `BsbAudioHandler`, and risks regressions in iOS/Android audio sessions, Bluetooth/CarPlay, lock-screen controls, and battery usage.
*   **Reason for Rejection:** Massively disproportionate engineering cost compared to keeping `just_audio` + a 300-line remuxer.

### Alternative E: Bundle Kokoro TTS Model On-Device (~80–90 MB)
*   **Pros:** Smaller total footprint than 616 MB of pre-generated audio.
*   **Cons:** High CPU/battery drain and thermal throttling on older mobile devices, non-instant chapter duration/scrubbing (must pre-synthesize chapters), native ONNX runtime dependency across 3 platforms, and harder QA/override of Biblical name pronunciations.
*   **Reason for Rejection:** Pre-generated static audio delivers instant playback, minimal battery draw, and verified pronunciations.

## Risks & Mitigations

*   **`AVPlayer` quirks with Opus-in-CAF seeking or variable speed (`0.75x–2.0x`) on older iOS/macOS:**
    *   *Mitigation:* Phase 0 is a hard hardware Go/No-Go gate testing `OggOpusToCafRemuxer` output directly inside `BsbAudioHandler` on real iOS and macOS devices before migrating the full pipeline. If a platform defect appears that cannot be fixed in the CAF header/chunks, fall back to Alternative C (HE-AAC v1 `.m4a`) or Alternative B (xHE-AAC `.mp4`).
*   **Loudness mismatch between Android and Apple (`OpusHead.output_gain`):**
    *   *Mitigation:* Normalize Kokoro PCM WAVs to a consistent LUFS target before Opus encoding, enforce `output_gain == 0` in the encoding script, and assert `outputGain == 0` in `database_builder`'s size/verification CLI.
*   **Multi-page Opus packets, variable frame sizes, or invalid Ogg files:**
    *   *Mitigation:* Implement full RFC 3533 multi-page packet reassembly, Ogg CRC-32 verification, RFC 6716 TOC frame-duration decoding (supporting both constant `mFramesPerPacket` and variable `mFramesPerPacket = 0` fallback), and golden round-trip tests against `afinfo` / `afconvert` on macOS.
*   **Peak disk & memory usage during download + remux on Apple:**
    *   *Mitigation:* At 16–24 kbps, even the longest chapter in the Bible (Psalm 119, ~14 min) is only ~1.7–2.5 MB; holding `<stem>.opus.part` + `<stem>.caf.part` briefly requires <5 MB temporary disk space and <10 MB transient isolate memory, both cleaned up immediately in `finally`.
*   **Orphaned Barry Hays `.mp3` files wasting up to 4 GB after upgrade:**
    *   *Mitigation:* Run an idempotent one-time cleanup of `<ApplicationSupport>/audio/hays/` when upgrading to the `'kokoro'` narrator version, logging reclaimed status without failing app startup if deletion encounters transient errors.

## Non-Functional Requirements

*   **Zero New Dependencies:** `OggOpusToCafRemuxer` uses only `dart:io`, `dart:isolate`, and `dart:typed_data`.
*   **Remux Latency:** Remuxing an average 3–4 minute chapter (~400–600 KB) completes in **<20 ms** off the UI isolate (`Isolate.run`), imperceptible inside the download flow.
*   **Privacy & Offline Reliability:** Unauthenticated HTTPS GET requests for static `.opus` files only; zero telemetry; all downloaded `.opus` / `.caf` files remain permanently in backup-excluded `<ApplicationSupport>/audio/kokoro/` until deleted by the user.
*   **Backward-Safe Upgrade:** Bumping `DatabaseHelper._databaseVersion` (`36` → `37`) replaces only read-only `database.db` and never touches `annotations.db`.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is split into five phases (Phase 0 through Phase 4). **Phase 0 is a hard Go/No-Go gate** before encoding all 1,189 chapters or modifying app database/UI code.

### Phase 0: Hardware Playback & Bitrate Spike (Go/No-Go Gate)

1.  Generate 2–3 representative Kokoro chapter WAVs (short chapter e.g. Psalm 117, medium e.g. Genesis 1, long e.g. Psalm 119) with sample-accurate verse timings.
2.  Encode each WAV to Ogg Opus at `16 kbps`, `20 kbps`, and `24 kbps` (`mono`, `VBR`, `20 ms` frames, `DTX` off, `output_gain = 0`).
3.  Prototype `OggOpusToCafRemuxer` and verify the generated `.caf` files with macOS `afinfo` and `afconvert -f WAVE` (confirming exact sample count, `mPrimingFrames`, `mRemainderFrames`, and zero decode errors).
4.  Run a temporary device spike loading the `.opus` (Android) and remuxed `.caf` (iOS + macOS) through `BsbAudioHandler`:
    *   Verify exact `duration`, verse-boundary alignment, scrubbing, Prev/Next verse, Repeat Verse (50 ms loop), Pause After Verse (lock-screen resume), and `0.75x`–`2.0x` playback speed.
    *   Perform blind listening test at `0.75x`, `1.0x`, `1.5x`, and `2.0x` to lock the production bitrate (`16`, `20`, or `24 kbps`).

*   **Phase 0 Checkpoint:** Go/No-Go sign-off on bitrate, iOS/macOS `.caf` seeking + speed stability, and Android `.opus` parity.

---

### Phase 1: Pure-Dart `OggOpusToCafRemuxer` & Unit Tests

#### 1. `flutter_app/lib/infrastructure/audio/ogg_opus_to_caf.dart` (Create)
*   **Type / Scope:** Pure-Dart Binary Demuxer/Muxer (`flutter_app`)
*   **Proposed Changes:**
    *   Define `OggOpusFormatException implements Exception`.
    *   Implement `Uint8List remuxOggOpusToCaf(Uint8List oggBytes)`:
        *   Full RFC 3533 Ogg page parser with Ogg CRC-32 validation, single-serial-number enforcement, and cross-page packet reassembly.
        *   RFC 7845 `OpusHead` parser (`version == 1`, `channels` 1 or 2, `preSkip`, `channelMappingFamily == 0`) and `OpusTags` skip.
        *   RFC 6716 §3.1 TOC byte frame-duration decoder (`const List<int>` config table + packet frame count codes `0..3`).
        *   Big-endian CAF v1 writer emitting `caff` header + `desc` + `chan` + `pakt` (with base-128 big-endian varint encoder, fast path for uniform `mFramesPerPacket`, general fallback for variable frame counts) + `data`.
    *   Implement `void validateOggOpus(Uint8List oggBytes)` (shared validation for Android without allocating CAF output).
    *   Implement file helper `Future<void> remuxOggOpusFileToCaf(String inputPath, String outputPath)` suitable for `Isolate.run`.

#### 2. `flutter_app/test/ogg_opus_to_caf_test.dart` (Create)
*   **Type / Scope:** Unit Tests (`flutter_app`)
*   **Proposed Changes:**
    *   Test synthetic single-page and multi-page Ogg Opus streams (including packets spanning >255-byte lacing segments and spanning page boundaries).
    *   Verify exact `desc`, `chan` (mono & stereo), `pakt` (`mNumberPackets`, `mNumberValidFrames`, `mPrimingFrames`, `mRemainderFrames`, varint encoding for sizes `< 128`, `128`, `>= 16384`), and `data` bytes.
    *   Test variable frame-duration packets (`mFramesPerPacket == 0` with paired varints).
    *   Test rejection of corrupt magic bytes, bad Ogg CRC-32, chained Ogg streams (mismatched serial), missing `OpusHead`/`OpusTags`, unsupported channel mapping family, truncated pages, and zero audio packets.
    *   Add an optional macOS-only test (or verification script) verifying `afinfo` / `afconvert` round-trip decode on a real fixture.

*   **Phase 1 Checkpoint:** `cd flutter_app && flutter analyze && flutter test test/ogg_opus_to_caf_test.dart`.

---

### Phase 2: Kokoro Corpus Ingestion, Size Tooling & DB v37

#### 3. `database_builder/audio_timings/kokoro/` & `kokoro_sizes.tsv` (Create)
*   **Type / Scope:** Vendored Timing & Size Assets (`database_builder`)
*   **Proposed Changes:**
    *   Copy the 1,189 Kokoro chapter timing files into `database_builder/audio_timings/kokoro/{OT,NT}/` (retaining `hays/` and `souer/` archived).
    *   Generalize `database_builder/bin/fetch_hays_audio_sizes.dart` (or add `fetch_audio_sizes.dart`) to support `.opus` extension, Opus MIME allowlist (`audio/opus`, `audio/ogg`, `application/ogg`, `application/octet-stream`), and optional local Ogg/Opus header check (`output_gain == 0`).
    *   Generate and commit `database_builder/audio_timings/kokoro_sizes.tsv` (1,189 rows of remote `.opus` sizes).

#### 4. `database_builder/lib/src/audio_timings_table.dart` & `audio_chapter_sizes_table.dart` (Modify)
*   **Type / Scope:** DB Builder Ingestion (`database_builder`)
*   **Proposed Changes:**
    *   Point default `timingsDirPath` to `'audio_timings/kokoro'` and default `sizesFilePath` to `'audio_timings/kokoro_sizes.tsv'`.
    *   Retain all 9 timing validation rules and 1,189-chapter size parity checks.

#### 5. `database_builder/test/` & `flutter_app/assets/database/database.db` (Modify)
*   **Type / Scope:** Builder Tests & Bundled Database Asset
*   **Proposed Changes:**
    *   Update builder tests to verify `audio_timings/kokoro` and `kokoro_sizes.tsv`.
    *   Rebuild `database.db` (`cd database_builder && dart run bin/main.dart`) and copy to `flutter_app/assets/database/database.db`.

*   **Phase 2 Checkpoint:** `cd database_builder && dart test && dart run bin/main.dart`.

---

### Phase 3: Download Service, URL Resolver, Database & Narrator Migration

#### 6. `flutter_app/lib/infrastructure/database.dart` (Modify)
*   **Type / Scope:** App SQLite Helper (`flutter_app`)
*   **Proposed Changes:** Increment `_databaseVersion` from `36` to `37` and update doc comment on `getAudioChapterSizes()` from MP3 to Opus.

#### 7. `flutter_app/lib/ui/settings/user_settings.dart` (Modify)
*   **Type / Scope:** Preferences & Migration (`flutter_app`)
*   **Proposed Changes:** Update `migrateAudioNarratorIfNeeded()` to migrate to `'kokoro'` (clearing saved `lastAudioBookId`, `lastAudioChapter`, and `lastAudioPositionMs` once).

#### 8. `flutter_app/lib/infrastructure/audio/audio_url_resolver.dart` (Modify)
*   **Type / Scope:** URL & Filename Resolver (`flutter_app`)
*   **Proposed Changes:**
    *   Update `defaultBaseUrl` to the Kokoro Opus base URL (per Phase 0 Q3).
    *   Update `getChapterFileName(bookId, chapter)` (remote `.opus` filename) and add `getLocalChapterFileName(bookId, chapter, {required bool isApplePlatform})` returning `.caf` on Apple platforms and `.opus` on Android.

#### 9. `flutter_app/lib/infrastructure/audio/audio_download_service.dart` (Modify)
*   **Type / Scope:** Consolidated Storage, Download, Remux & Delete Facade (`flutter_app`)
*   **Proposed Changes:**
    *   Switch active directory from `<AppSupport>/audio/hays/` to `<AppSupport>/audio/kokoro/`.
    *   Add idempotent legacy cleanup removing `<AppSupport>/audio/hays/` when present (leaving `<AppSupport>/audio/` intact so backup exclusion persists).
    *   Update `_allowedContentTypes` to Opus/Ogg MIME types and update filename/part regexes for `.opus` (Android) / `.caf` (Apple) plus `.opus.part` and `.caf.part` sweeping in `ensureIndexed()` and `deleteAll()`.
    *   Integrate `validateOggOpus` (Android) and `Isolate.run(() => remuxOggOpusFileToCaf(...))` (Apple) inside `_performDownload`, enforcing cancellation checks before and after remux, mapping `OggOpusFormatException` to `AudioDownloadErrorKind.corruptResponse`, and cleaning up all `.part` files on error or cancel.

#### 10. `flutter_app/test/audio_url_resolver_test.dart` & `audio_download_service_test.dart` (Modify)
*   **Type / Scope:** Unit & Local `HttpServer` Integration Tests (`flutter_app`)
*   **Proposed Changes:**
    *   Serve a real tiny Ogg Opus fixture from local `HttpServer`.
    *   Test Android path (`isApplePlatform: false` → commits `.opus`) and Apple path (`isApplePlatform: true` → downloads `.opus`, remuxes to valid `.caf`, deletes `.opus.part`, indexes `.caf` bytes).
    *   Test corrupt payload rejection (`AudioDownloadErrorKind.corruptResponse`), cancellation during/after download leaving zero `.part` or `.caf` files, `Cancel -> Stop -> Delete`, and legacy `audio/hays/` cleanup.

*   **Phase 3 Checkpoint:** `cd flutter_app && flutter analyze && flutter test test/audio_url_resolver_test.dart test/audio_download_service_test.dart`.

---

### Phase 4: Playback Handler, Attribution UI & Full Verification

#### 11. `flutter_app/lib/infrastructure/audio/bsb_audio_handler.dart` (Modify)
*   **Type / Scope:** Audio Service Handler (`flutter_app`)
*   **Proposed Changes:** Remove `androidExtractorOptions` MP3 flags from `ProgressiveAudioSourceOptions` in `_prepareChapterInPlayer` (keeping `DarwinAssetOptions(preferPreciseDurationAndTiming: true)`).

#### 12. `flutter_app/lib/ui/settings/audio/audio_manager_page.dart` & Tests (Modify)
*   **Type / Scope:** Settings Audio Downloads UI (`flutter_app`)
*   **Proposed Changes:** Update narrator credit line (per Phase 0 Q3) and update assertions in `flutter_app/test/audio_manager_page_test.dart` and `audio_playback_manager_test.dart`.

*   **Phase 4 Checkpoint:** `cd flutter_app && flutter analyze && flutter test`.

### Verification Plan

*   **Automated Gates:** All Phase 1–4 test suites pass (`dart test`, `dart run bin/main.dart`, `flutter analyze`, `flutter test`) with zero external network calls.
*   **Manual Real-Device Matrix (Android API 24+, iOS 15+, macOS 12+):**
    1.  **Upgrade from Barry Hays:** Install over a v2.10.x build containing downloaded `.mp3` files in `audio/hays/` and a saved resume position. Confirm DB upgrades to v37, resume position resets once, `audio/hays/` is reclaimed, and `<AppSupport>/audio/` backup exclusion remains set.
    2.  **Download + Remux + Offline Playback:** Download Genesis 1 and Psalm 119 on iOS, macOS, and Android. Confirm single `.opus` network request in server/proxy logs, fast remux (<20 ms), and instant offline playback in Airplane Mode.
    3.  **All Playback Features:** Verify live verse highlighting + auto-scroll, Play from Verse, Passage Range playback, Prev/Next verse stepping, Repeat Verse / Repeat Range tight loops, Pause After Verse with screen locked, near-end pre-download across chapter boundaries, and all playback speeds (`0.75x`, `1.0x`, `1.25x`, `1.5x`, `1.75x`, `2.0x`).
    4.  **Loudness Parity:** Compare playback volume of the same chapter side-by-side on Android and iOS to confirm `output_gain == 0` normalization parity.
    5.  **Delete & Cancel Invariants:** Cancel mid-book download, delete single chapter, delete active playing chapter, and `Delete All`; verify zero leftover `.opus.part` or `.caf.part` files and immediate player stop/reset on active delete.
