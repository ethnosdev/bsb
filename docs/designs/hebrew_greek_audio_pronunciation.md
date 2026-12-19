# Using TTS for Biblical Hebrew And Greek

## Phase 1: Corpus Audit, Deduplication & Key Strategy (Day 1)

Because you are including **both lemmas and inflected forms**, deduplication is critical to keep pack sizes and API costs down.

1. **Extract Exact Unique Counts from Your Bible DB**
   * Pull the union of all **lemmas** and all **inflected surface forms** for OT and NT.
   * Normalize every entry to a **canonical pronunciation key**:
     * **OT Hebrew:** Unicode NFC → strip cantillation marks (`U+0591`–`U+05AF`), *sof pasuk*, and punctuation → keep consonants + *niqqud* (`U+05B0`–`U+05C7`).
     * **NT Greek:** Unicode NFC → lowercase (preserve proper-noun capitalization only if needed, though phonetically identical) → strip punctuation → convert trailing grave accents (`τὸν`) to acute (`τόν`) since grave accents only mark verse-context phrasing, not a different isolated pronunciation.
   * **Automatic Deduplication:** Whenever a lemma is phonetically identical to an inflected form (e.g., `מֶלֶךְ`, `λόγος`, `ἐν`), they collapse to the exact same `word_key` and share one audio clip.
2. **Handle Special Textual Overrides Early**
   * Build a small manual `overrides.json` map for words whose written form should *not* be read literally—most importantly the Hebrew Tetragrammaton (`יְהוָה` / `יְהֹוָה` → `אֲדֹנָי`), *Qere/Ketiv* forms (like `יְרוּשָׁלִַם` → `יְרוּשָׁלַיִם`), and any Aramaic sections in Daniel/Ezra.

---

## Phase 2: Solving the Single-Word TTS Problem (Days 2–3)

Neural TTS models—even when driven by SSML IPA—rely on surrounding sentence context to calibrate pitch, pacing, breathing, and consonant release. Sending an isolated word frequently causes clipped initial plosives, swallowed final syllables, unnatural downward pitch drops, or robotic stress.

Before generating anything at scale, run a structured experiment on your Golden Test Suite comparing **three framing techniques**:

### Technique A: Carrier Phrase + Deterministic Timestamp Slicing (Primary Candidate)
Embed the target word inside a short, neutral sentence so the neural model generates natural prosody, flanked by clean pauses so co-articulation does not bleed into the target word:
* **OT Modern Hebrew:** `הַמִּלָּה הִיא, <break time="350ms"/> [WORD] <break time="350ms"/>. תּוֹדָה.`
* **NT Modern Greek:** `Η λέξη είναι, <break time="350ms"/> [WORD] <break time="350ms"/>. Ευχαριστώ.`
* **NT Erasmian (`en-US` or Multilingual voice):** `The word is, <break time="350ms"/> <phoneme alphabet="ipa" ph="...">word</phoneme> <break time="350ms"/>. Next.`
* **How to slice reliably:** Do **not** rely purely on fragile silence detection if you can avoid it.
  * **Azure Speech** emits exact millisecond `WordBoundary` events (and supports `<bookmark>` tags) during synthesis.
  * **Google Cloud TTS** supports SSML `<mark name="start"/> [WORD] <mark name="end"/>` with returned timepoints.
  * Slice the WAV using those exact timestamps (plus a small safety buffer of ~30ms), then trim residual silence cleanly with `ffmpeg`.

### Technique B: Multi-Word List Batching + Slicing (Efficiency Candidate)
Put 8–10 target words in one request, buffered by a dummy first word and dummy last word (so no real target sits at the sentence edge where weird prosody happens), separated by commas/periods and `<break time="500ms"/>` + `<mark>` tags.
* **Pros:** Often yields even flatter, more uniform "dictionary reader" intonation than a full sentence, AND reduces API call overhead by ~10x.
* **Cons:** Requires strict verification that a glitch in word #4 doesn't shift timestamps for words #5–10 (solvable via `<mark>` tags + clip-count assertions).

### Technique C: Isolated Word + Prosody Tuning (Baseline Control)
Send the word alone with `<prosody rate="0.85">` and `<break time="150ms"/>` before/after. Include this strictly as a control to measure how much Techniques A and B actually improve clarity.

---

## Phase 3: Preprocessing & TTS Engine Bake-Off (Days 3–4)

Run your Golden Test Suite across all three packs and framing techniques:

1. **Pack Input Preparation**
   * **OT Modern Hebrew:** Compare cleaned pointed Hebrew text directly vs. G2P-generated IPA (e.g., testing `phonikud` rules) on `he-IL` voices.
   * **NT Modern Greek:** Convert Polytonic → Monotonic Greek for native `el-GR` voices.
   * **NT Erasmian Greek:** Convert Polytonic Greek → Erasmian IPA. **Test `en-US` and Multilingual Neural voices** alongside `el-GR` voices (`el-GR` voices generally lack `/h/` and resist hard `/b, d, g/`, whereas `en-US` / `MultilingualNeural` voices typically render Erasmian IPA far more accurately).
2. **Candidate Engines to Benchmark**
   * **Microsoft Azure Speech** (`he-IL`, `el-GR`, `en-US`, `MultilingualNeural`) — best overall combination of SSML `<phoneme>`, `<bookmark>`/`WordBoundary` timestamps, and stable batch pricing.
   * **Google Cloud TTS** (Neural2 / Chirp 3 HD) — strong alternative; verify whether `<mark>` timepoints + `<phoneme>` work together on your chosen voice tier.
   * **OpenAI TTS / ElevenLabs** *(optional benchmark only for OT Hebrew / NT Modern Greek via Technique A/B; skip for Erasmian due to weaker deterministic IPA control)*.
3. **Evaluation Harness**
   * Generate a static local `review.html` table showing each Golden Test word with side-by-side `<audio>` buttons for every `(Engine × Framing Technique)` combination so you can rapidly blind-test and pick a clear winner per pack.

---

## Phase 4: Master Archive, 16 kbps Opus Pipeline & SQLite Packaging (Day 5)

### 1. Two-Stage Audio Pipeline (Master → Delivery)
Never throw away your raw TTS output—storing lossless masters lets you tweak loudness, trimming, or bitrate later without paying TTS API fees again.
* **Stage 1 — Master Archive:** Synthesize directly to **24 kHz or 48 kHz, 16-bit Mono WAV** (compress locally to **FLAC** if you want ~50% smaller lossless storage). Store masters locally or in a private R2 archive bucket.
* **Stage 2 — Post-Processing & Transcoding (`ffmpeg`):**
  1. Slice target word from carrier/batch master using timestamps.
  2. Trim dead silence carefully, keeping **~15–25ms of leading/trailing pad** plus a **5–10ms micro fade-in/fade-out** (eliminates playback clicks and prevents clipping hard initial consonants like `פּ`, `τ`, `κ`).
  3. Normalize loudness consistently across all words (EBU R128 / `-16 LUFS`, true peak `-1.5 dBTP`).
  4. Encode to **16 kbps Mono Opus** (`libopus`, `-b:a 16k -vbr on -ac 1`).
     * *Test to run:* Compare `-application voip` (specifically optimized for speech intelligibility at low bitrates) vs. `-application audio` on sibilants (`שׁ`, `שׂ`, `σ`, `ζ`, `θ`) at 16 kbps.
* **Cross-Platform Container Check (Important!):**
  * Decide the container wrapping your Opus packets inside the SQLite BLOB: `.ogg`/`.opus` vs. `.caf`/`.mp4` vs. decoding via an in-app Opus decoder.
  * **Test playback on real iOS and Android devices during this phase**—Android plays Ogg/Opus natively everywhere, while iOS native `AVAudioPlayer` historically prefers Opus inside `.caf` or `.mp4` (unless your app framework already bundles a cross-platform Opus decoder).

### 2. SQLite Pack Design & R2 Hosting
Build three self-contained SQLite files:
* `ot-hebrew-modern-v1.sqlite`
* `nt-greek-modern-v1.sqlite`
* `nt-greek-erasmian-v1.sqlite`

**Recommended Schema:**
```sql
CREATE TABLE metadata (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
) WITHOUT ROWID;

CREATE TABLE audio (
  word_key TEXT PRIMARY KEY,
  clip BLOB NOT NULL,
  duration_ms INTEGER NOT NULL
) WITHOUT ROWID;
```
* **Build optimizations:** Set `PRAGMA page_size = 4096;` (at 16 kbps, an average ~0.9s word is only **~1.8–2.5 KB**, so almost every audio BLOB fits cleanly inside a single 4 KB SQLite page with zero overflow!), set `PRAGMA journal_mode = DELETE;`, and run `VACUUM;` as the final build step.
* **Projected Pack Sizes (Lemmas + All Inflected Forms @ 16 kbps Opus):**
  * **OT Modern Hebrew (~55k–75k unique keys):** ~120–180 MB
  * **NT Modern Greek (~20k–22k unique keys):** ~45–55 MB
  * **NT Erasmian Greek (~20k–22k unique keys):** ~45–55 MB
* **Cloudflare R2 Manifest:** Host a small `manifest.json` alongside the `.sqlite` files containing `pack_id`, `version`, `url`, `size_bytes`, `sha256`, `word_count`, and `codec_container`. Because R2 has zero egress fees and supports HTTP Range requests, your app can display exact download sizes, support pause/resume, verify SHA-256 checksums, and swap packs cleanly.

---

## Phase 5: Pilot Book Run, Automated QA & Device Integration (Days 6–7)

Before running the full Bible (~100k+ total audio clips across the 3 packs), run an end-to-end pilot on **Ruth (OT)** and **1 John + Mark 1–4 (NT)** (~1,000–1,500 unique words per pack):

1. **Automated QA Gate (Run on every generated clip):**
   * **Duration bounds:** Flag any clip `< 180ms` (clipped/failed slice) or `> 3.5s` (hallucination/failed break).
   * **Energy / Silence check:** Flag clips with near-zero RMS volume or high peak clipping.
   * **Edge energy check:** Flag clips where energy at `t=0ms` or `t=end` is abnormally high (catches bad slicing that cut off a syllable!).
   * **Optional STT Spot-Check:** Run 100 random Modern Hebrew and Modern Greek pilot clips through Whisper to catch systemic normalization bugs early.
2. **Real-Device App Integration Test:**
   * Download the 3 pilot `.sqlite` files from a test R2 bucket.
   * Verify instant tap-to-play latency reading BLOBs from SQLite on iOS/Android.
   * Verify the NT toggle (`Modern Greek` vs. `Erasmian`) switches packs seamlessly and handles missing/fallback keys cleanly.
3. **Final Cost & Runtime Projection:** Extrapolate exact API cost, generation wall-clock time, and final `.sqlite` byte sizes before launching the full Bible batch build.

---

## The Golden Test Suite

Use these exact word lists in **Phase 2 & 3** to stress-test single-word framing, pronunciation rules, lemmas vs. inflected forms, and 16 kbps Opus clarity.

### Suite A: OT Modern Hebrew (36 Words)

| Category                       | Word (Pointed) | Type      | What to Listen For / Trap Tested                                       |
| :----------------------------- | :------------- | :-------- | :--------------------------------------------------------------------- |
| **Ultra-Short / Clipping**     | `לֹא`           | Lemma     | Short 1-syllable word; check for abrupt clipping or rushed tone        |
|                                | `אֶת`           | Lemma     | Final `t` often swallowed in isolated TTS                              |
|                                | `מִן`           | Lemma     | Final nasal `n` clarity                                                |
|                                | `כִּי`           | Lemma     | Hard `k` (dagesh) + clean `i` vowel                                    |
|                                | `גַּם`           | Lemma     | Initial plosive `g` not clipped                                        |
| **Dagesh (Hard vs. Soft)**     | `בֵּן`           | Lemma     | Hard `b` (*ben*)                                                       |
|                                | `לְבֵן`          | Inflected | Soft `v` (*leven*) after vocal shva                                    |
|                                | `פֶּה`           | Lemma     | Hard `p` (*pe*)                                                        |
|                                | `בְּפִי`          | Inflected | Soft `f` (*befi*), not *bepi*                                          |
|                                | `בַּיִת`          | Lemma     | Hard `b` (*bayit*)                                                     |
|                                | `בְּבַיִת`         | Inflected | Hard `b` then soft `v` (*bevayit*)                                     |
| **Kamatz Katan & Hatef**       | `כָּל`           | Lemma     | Must be *kol* ("o"), **not** *kal*                                     |
|                                | `חָכְמָה`         | Lemma     | Must be *chokhma* ("o"), **not** *chakhma*                             |
|                                | `וַיָּקָם`         | Inflected | Final syllable *kamatz katan* (*vayakom*)                              |
|                                | `אֱלֹהִים`        | Lemma     | Clean *e-lo-him* with audible `h`                                      |
|                                | `עֲבֹדָה`         | Lemma     | Clean *avoda*                                                          |
| **Gutturals & Furtive Patach** | `רוּחַ`          | Lemma     | Furtive patach read **before** final guttural (*ru-ach*, not *ru-cha*) |
|                                | `מָשִׁיחַ`         | Lemma     | Furtive patach (*mashi-ach*)                                           |
|                                | `זֶרַע`          | Lemma     | Final ayin with patach (*zera*)                                        |
|                                | `יָדַע`          | Lemma     | Clean *yada*                                                           |
| **Shva (Vocal vs. Silent)**    | `בְּרֵאשִׁית`       | Inflected | Initial vocal shva (*bereshit*); tests Opus sibilant `sh`              |
|                                | `שְׁמַע`          | Inflected | Initial vocal shva (*shema*)                                           |
|                                | `וַיֹּאמֶר`        | Inflected | Penultimate stress (*vayomer*)—huge Biblical frequency                 |
|                                | `וַיְהִי`         | Inflected | Tricky cluster (*vayhi*)                                               |
|                                | `יִשְׂרָאֵל`        | Lemma     | Silent shva + sin (`s`) (*yisrael*)                                    |
| **Sin vs. Shin & Special**     | `שָׁלוֹם`         | Lemma     | Shin = `sh` (*shalom*)                                                 |
|                                | `שָׂרָה`          | Lemma     | Sin = `s` (*sara*) — verifies TTS reads the dot position               |
|                                | `יְרוּשָׁלַיִם`      | Lemma     | Standard Qere pronunciation (*yerushalayim*)                           |
|                                | `יְהוָה`         | Lemma     | **Override test:** must output *Adonai* (`אֲדֹנָי`), not garbled vowels   |
| **Lemma → Complex Inflected**  | `פָּקַד`          | Lemma     | Baseline 3-letter root (*pakad*)                                       |
|                                | `וַיַּפְקִדֵהוּ`      | Inflected | Long prefixed + suffixed verb (*vayafkidéhu*)                          |
|                                | `דָּבָר`          | Lemma     | Baseline noun (*davar*)                                                |
|                                | `וּבִדְבָרְךָ`       | Inflected | Prefixes + possessive suffix (*uvidvarkha*)                            |
|                                | `שָׁחָה`          | Lemma     | Baseline root (*shacha*)                                               |
|                                | `וַיִּשְׁתַּחֲווּ`      | Inflected | Long multi-syllable prosody stress test (*vayishtachavu*)              |
|                                | `וִידַעְתֶּם`       | Inflected | Final stress + silent shva (*vidatem*)                                 |

---

### Suite B: NT Greek — Shared for Modern Greek & Erasmian Packs (36 Words)

Run this exact same list through **both** NT pipelines to verify each pronunciation standard cleanly diverges where expected.

| Category                          | Word (Polytonic)   | Type      | Modern Greek Expectation                   | Erasmian Expectation                         |
| :-------------------------------- | :----------------- | :-------- | :----------------------------------------- | :------------------------------------------- |
| **Ultra-Short / Clipping**        | `ὁ`                | Lemma     | *o* (no `h`, not clipped)                  | *ho* (clear `/h/` onset)                     |
|                                   | `ἡ`                | Lemma     | *i* ("ee")                                 | *hē* ("hay")                                 |
|                                   | `ἐν`               | Lemma     | *en* (final `n` clear)                     | *en* (final `n` clear)                       |
|                                   | `εἰς`              | Lemma     | *is* ("ees")                               | *eis* ("ace")                                |
|                                   | `οὐ`               | Lemma     | *u* ("oo")                                 | *ou* ("oo")                                  |
|                                   | `δέ`               | Lemma     | *dhe* (soft `th` as in *this*)             | *de* (hard `d`)                              |
|                                   | `καί`              | Lemma     | *ke*                                       | *kai* ("kye")                                |
| **Breathings (Rough vs. Smooth)** | `ἅγιος`            | Lemma     | *ayios* (silent breathing, soft `g`)       | *hagios* (`/h/` + hard `g`)                  |
|                                   | `ἀγάπη`            | Lemma     | *agapi* (no `h`, final *i*)                | *agapē* (no `h`, final *ay*)                 |
|                                   | `ὕδωρ`             | Lemma     | *idhor*                                    | *hydōr* (`/h/` + `u/y` + hard `d`)           |
|                                   | `υἱός`             | Lemma     | *ios*                                      | *huios* (`/h/` on diphthong)                 |
|                                   | `ὥρα`              | Lemma     | *ora*                                      | *hōra* (`/h/`)                               |
|                                   | `ῥῆμα`             | Lemma     | *rima*                                     | *hrēma* or *rēma* (tests rough rho handling) |
| **Voiced Stops (`β, γ, δ`)**      | `βασιλεία`         | Lemma     | *vasilia* (`v`)                            | *basileia* (`b`, `ei`)                       |
|                                   | `γῆ`               | Lemma     | *yi*                                       | *gē* (hard `g`, `ē`)                         |
|                                   | `δόξα`             | Lemma     | *dhoxa* (soft `dh`)                        | *doksa* (hard `d`)                           |
|                                   | `Δαυίδ`            | Lemma     | *Dhavidh*                                  | *Dauid* (or *David*)                         |
| **Vowels & Iotacism**             | `ζωή`              | Lemma     | *zoi*                                      | *zōē* (`dz` or `z`, long `o`, `ē`)           |
|                                   | `ψυχή`             | Lemma     | *psichi* (`ch` fricative)                  | *psychē* (clear `ps` onset!)                 |
|                                   | `εἰρήνη`           | Lemma     | *irini*                                    | *eirēnē*                                     |
|                                   | `οἶκος`            | Lemma     | *ikos*                                     | *oikos* ("oy-kos")                           |
|                                   | `κύριος`           | Lemma     | *kirios*                                   | *kyrios*                                     |
| **Diphthongs (`αυ, ευ, ου`)**     | `αὐτός`            | Lemma     | *aftos* (`af` before `t`)                  | *autos* ("ow-tos")                           |
|                                   | `εὐαγγέλιον`       | Lemma     | *evangelion* (`ev` + `ng`)                 | *euangelion* (`eu` + `ng`)                   |
|                                   | `εὐχαριστῶ`        | Inflected | *efcharisto* (`ef` before `ch`)            | *eucharistō*                                 |
|                                   | `οὐρανός`          | Lemma     | *uranos*                                   | *ouranos*                                    |
|                                   | `αἷμα`             | Lemma     | *ema*                                      | *haima* (`/h/` + "ai")                       |
| **Consonants & Clusters**         | `ἄγγελος`          | Lemma     | *angelos* (`γγ` = `ng`)                    | *angelos* (`γγ` = `ng`)                      |
|                                   | `ἐκκλησία`         | Lemma     | *eklisia*                                  | *ekklēsia*                                   |
|                                   | `χριστός`          | Lemma     | *christos*                                 | *christos* (checks `χ` + `st` at 16k Opus)   |
|                                   | `θεός`             | Lemma     | *theos*                                    | *theos* (checks `θ` sibilance at 16k Opus)   |
|                                   | `φῶς`              | Lemma     | *fos*                                      | *phōs* (`f` + final `s`)                     |
| **Iota Subscript & Grave**        | `ἀρχῇ`             | Inflected | *archi* (iota subscript silent)            | *archē* (iota subscript silent)              |
|                                   | `τὸν`              | Inflected | *ton* (grave normalized to acute)          | *ton* (grave normalized to acute)            |
| **Lemma → Complex Inflected**     | `λύω`              | Lemma     | *lio*                                      | *lyō*                                        |
|                                   | `λελυμένος`        | Inflected | *lelimenos*                                | *lelymenos*                                  |
|                                   | `λαμβάνω`          | Lemma     | *lamvano*                                  | *lambanō*                                    |
|                                   | `παρελάβομεν`      | Inflected | *parelavomen*                              | *parelabomen*                                |
|                                   | `εὐαγγελιζομένοις` | Inflected | *evangelizomenis* (7-syllable stress test) | *euangelizomenois* (7-syllable IPA test)     |
|                                   | `ἐπιγινώσκοντες`   | Inflected | *epiyinoskontes*                           | *epiginōskontes*                             |

*(Tip: Notice that the Greek suite actually gives you 40 words total once you count the 6 lemma/inflected pairs at the bottom—a great compact size that takes seconds to synthesize and ~5 minutes to listen through per engine.)*

---

### Suggested First Action
Start with **Phase 2 & 3 on just 10 words from each list** (picking 2 from each category above) using **Azure Speech** (and optionally Google Cloud TTS) to immediately compare:
1. **Isolated word** vs. **Carrier phrase + timestamp slice** vs. **5-word list batch + slice**
2. **16 kbps Opus (`voip` vs. `audio`)** compared back-to-back against the master WAV on your phone.

Once you confirm which framing technique eliminates single-word artifacts and sounds crisp at 16 kbps Opus, scaling to the full Golden Test Suite and pilot books will be straightforward.