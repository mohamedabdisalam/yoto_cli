# Add Tracks to an Existing Playlist — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `spool add <url...> --to <playlist>` appends one chapter per YouTube video to an existing Yoto MYO playlist, keeping everything already on it and the same card ID.

**Architecture:** Read the playlist as lossless untyped JSON (`JSONValue`), append new chapters with a pure `PlaylistAppender`, and POST the whole object back with its `cardId`. `AddPipeline` gains a target (`.new` / `.existing`) and reuses phase 1's download → upload → transcode steps; it re-reads the playlist before writing, writes a backup, and verifies afterwards.

**Tech Stack:** Swift 6.2, Swift 6 language mode, Swift Testing, swift-argument-parser (CLI only).

**Spec:** `docs/superpowers/specs/2026-12-01-add-to-playlist-design.md` (builds on `docs/superpowers/specs/2026-11-27-spool-design.md`)

## Global Constraints

- Swift 6 language mode, strict concurrency; platform `.macOS(.v14)`; no new package dependencies. ArgumentParser only in `SpoolCLI`/`spool`.
- SpoolKit uses Foundation, CryptoKit, Network, Security only.
- Unit tests make no network calls (127.0.0.1 loopback only) and run no real subprocesses; use `FakeHTTPClient` (a FIFO response queue) and `FakeProcessRunner` in `Tests/SpoolKitTests/Support/`.
- The Yoto client ID never appears in the repo, fixtures, logs or test output; fixtures use `test-client`.
- Existing playlist data must round-trip without loss: every field Yoto returns, including `null`s and fields spool doesn't model, is sent back unchanged except as this plan states.
- Server-owned fields stripped before POST: `createdAt`, `updatedAt`, `userId`, `deleted`. `cardId` must be set in the POST body.
- New chapter shape = phase 1's (`ContentBuilder`): default icon `yoto:#aUm9i3ex3qqAMYBv-i-O-pYMKuMJGICtR3Vhf289u2Q`, `type: "audio"`, `trackUrl: "yoto:#<sha256>"`, chapter title = track title = video title, one track per chapter, chapter key = track key.
- `GET /content/{cardId}` is called without `playable`/`signingType`.
- `--to` only ever targets a playlist present in `GET /content/mine`; an exact `cardId` match wins over a title match; titles match exactly after trimming whitespace (case-sensitive).
- Duplicate rule: a video is skipped if its title, trimmed and case-insensitive, equals an existing chapter title or a video already chosen earlier in the same run.
- Backups: `~/Library/Application Support/spool/backups/<cardId>-<yyyyMMdd'T'HHmmss>.json`, permissions `0600`, written before every update POST.
- If any new video fails, no update POST is made (phase 1 guarantee).
- `--new --dry-run` stays offline (no client ID or sign-in needed); `--to --dry-run` needs sign-in.
- Phase 1 behaviour of `spool add --new` is unchanged.

## Review Focus

1. **Playlist edited in the Yoto app while spool downloads** → spool appends to the re-read copy, so the app edit survives (Task 4 test `appendsToFreshCopy`).
2. **Playlist with no chapters, or `content.chapters` missing** → append works and creates the array (Task 2 test `appendsToEmptyPlaylist`).
3. **Yoto's update silently drops or reorders chapters** → `verifyFailed` naming the card ID and the backup path, exit non-zero (Task 4 test `verifyMismatchFails`).
4. **Not signed in with `--to --dry-run`** → fails with "Not signed in" before any yt-dlp call (Task 4 test `existingDryRunNeedsSignInBeforeYtDlp`).
5. **Two new URLs whose videos share a title, or a title differing only in case/whitespace from an existing chapter** → second/duplicate skipped with a note, not uploaded (Task 4 test `skipsDuplicatesCaseInsensitively`).

---

### Task 1: Lossless JSON value and Yoto read/update calls

**Files:**
- Create: `Sources/SpoolKit/Yoto/JSONValue.swift`
- Modify: `Sources/SpoolKit/Yoto/YotoClient.swift`
- Test: `Tests/SpoolKitTests/Yoto/JSONValueTests.swift`, `Tests/SpoolKitTests/Yoto/YotoClientTests.swift`
- Fixture (exists): `Tests/SpoolKitTests/Fixtures/content_existing.json`

**Interfaces:**
- Consumes: `YotoClient.call(_:_:body:contentType:)` (private plumbing), `Self.encodePath`.
- Produces:
  - `public enum JSONValue: Codable, Sendable, Equatable { case object([String: JSONValue]), array([JSONValue]), string(String), int(Int), double(Double), bool(Bool), null }` with helpers `subscript(key: String) -> JSONValue?` (get/set on `.object`; set on non-object is a no-op), `var stringValue: String?`, `var intValue: Int?` (`.int`, or `.double` rounded), `var arrayValue: [JSONValue]?`.
  - `YotoClient.getContent(cardId: String) async throws -> JSONValue` — `GET /content/{encoded cardId}`; returns the value under `"card"` if present, else the whole object; throws `SpoolError.badPlaylist(cardId:)` if the result is not an object.
  - `YotoClient.updateContent(_ card: JSONValue) async throws` — `POST /content`, `Content-Type: application/json`, body = encoded `card`.

- [ ] **Step 1: Write failing tests**
  - `JSONValueTests.roundTripsFixture`: decode `content_existing.json` → encode → decode again; the two values are `==`.
  - `JSONValueTests.keepsNullsAndIntegers`: decoding `{"a":null,"b":60,"c":1.5,"d":true}` gives `.null`, `.int(60)`, `.double(1.5)`, `.bool(true)`; re-encoded JSON text contains `"b":60` (not `60.0`) and `"a":null`.
  - `YotoClientTests.getContentUnwrapsCard`: fake returns the fixture; result `["cardId"]?.stringValue == "card1"`; request is `GET https://api.yotoplay.com/content/card1` with no query string and a Bearer header.
  - `YotoClientTests.getContentRejectsNonObject`: fake returns `[]` → throws `SpoolError.badPlaylist(cardId: "card1")`.
  - `YotoClientTests.updateContentPostsWholeCard`: `updateContent(.object(["cardId": .string("card1"), "title": .string("T")]))` → one `POST /content` whose decoded body equals that value, `Content-Type: application/json`.
- [ ] **Step 2: Run** `swift test --filter "JSONValueTests|YotoClientTests"` → FAIL (types/methods missing).
- [ ] **Step 3: Implement** `JSONValue` (decode order: null, bool, int, double, string, array, object), the two client methods, and `SpoolError.badPlaylist(cardId: String)` with message `Playlist <cardId> came back in a shape spool doesn't understand; nothing was changed.` (add to `SpoolError.message(for:)`).
- [ ] **Step 4: Run** `swift test --filter "JSONValueTests|YotoClientTests"` → PASS.
- [ ] **Step 5: Commit** `feat: lossless JSON value; read and update playlist content`

### Task 2: Playlist appender, finder and backup

**Files:**
- Create: `Sources/SpoolKit/Yoto/PlaylistAppender.swift`, `Sources/SpoolKit/Yoto/PlaylistFinder.swift`, `Sources/SpoolKit/System/PlaylistBackup.swift`
- Modify: `Sources/SpoolKit/System/SpoolPaths.swift` (add `public var backups: URL { root/"backups" }`), `Sources/SpoolKit/SpoolError.swift`
- Test: `Tests/SpoolKitTests/Yoto/PlaylistAppenderTests.swift`, `Tests/SpoolKitTests/Yoto/PlaylistFinderTests.swift`, `Tests/SpoolKitTests/System/PlaylistBackupTests.swift`

**Interfaces:**
- Consumes: `JSONValue` (Task 1), `TranscodedTrack`, `ContentBuilder.defaultIcon`, `CardSummary`.
- Produces:
  - `public enum PlaylistAppender`
    - `static func chapterTitles(_ card: JSONValue) -> [String]`
    - `static func chapterKeys(_ card: JSONValue) -> [String]`
    - `static func normalized(_ title: String) -> String` — trimmed, lowercased (used for the duplicate rule).
    - `static func append(_ tracks: [TranscodedTrack], to card: JSONValue, cardId: String, makeKey: () -> String = PlaylistAppender.randomKey) -> JSONValue`
    - `static func randomKey() -> String` — 9 characters from `A–Z a–z 0–9 _ -`.
  - `public enum PlaylistFinder { static func find(_ query: String, in cards: [CardSummary]) throws -> CardSummary }`
  - `public enum PlaylistBackup { static func write(_ card: JSONValue, cardId: String, to dir: URL, now: Date) throws -> URL }`
  - New `SpoolError` cases + messages (exact copy):
    - `playlistNotFound(String)` → `No playlist called "<query>". Run "spool ls" to see your playlists.`
    - `playlistAmbiguous([CardSummary])` → first line `More than one playlist is called "<title>":`, then one line per card `  <title> (<cardId>)`, then `Run again with the card ID, e.g. --to <first cardId>.`
    - `nothingToAdd` → `Nothing to add: every video is already on the playlist.`
    - `verifyFailed(cardId: String, backup: String)` → `Saved, but playlist <cardId> doesn't look right afterwards. Check it in the Yoto app. A copy from before the change is at <backup>.`

`append` rules: start from `card`; remove `createdAt`, `updatedAt`, `userId`, `deleted`; set `cardId`; create `content` / `content.chapters` if missing; append one chapter per track in order, shaped as `ContentBuilder` does, with key from `makeKey()` regenerated until unique against all existing chapter and track keys and keys already issued; `overlayLabel` (chapter and track) = the chapter's 1-based position in the final list (planner's ruling: this equals "continue the numbering" for spool-made playlists and is the spec's fallback otherwise, so one rule covers both); recompute `metadata.media.duration` and `metadata.media.fileSize` as sums over every track of every chapter (missing values count 0; create `metadata`/`media` if missing); if `metadata.media.readableFileSize` exists, set it to `(fileSize / 1_048_576 * 10).rounded() / 10`. Nothing else changes.

- [ ] **Step 1: Write failing tests** (fixture = `content_existing.json` unwrapped from `"card"`; two tracks `TranscodedTrack(title: "New A", sha256: "shaA", duration: 30, fileSize: 1000, channels: "stereo", format: "aac")` and `"New B"`/`"shaB"`/`40`/`2000`)
  - `preservesExistingChaptersAndUnknownFields`: result's first 3 chapters `==` the fixture's 3 chapters; `content.playbackType == "linear"`, `content.config.resumeTimeout == 2592000`, `metadata.description == "test again"`, `metadata.creators.status == "private"`, `title == "MY test card"` all unchanged.
  - `appendsChaptersInOrder`: `chapterTitles == ["BabyElephantWalk60","Fanfare60","CantinaBand3","New A","New B"]`; chapter 4 track `trackUrl == "yoto:#shaA"`, `type == "audio"`, `display.icon16x16 == ContentBuilder.defaultIcon`, `overlayLabel == "4"`; chapter 5 `overlayLabel == "5"`.
  - `keysAreUniqueAgainstExisting`: `makeKey` returns `"PmeUAfNAu"`, `"PmeUAfNAu"`, `"k1"`, `"k2"` in sequence → new keys `["k1","k2"]`; chapter key == its track key.
  - `recomputesTotals`: `metadata.media.duration == 123 + 70`, `fileSize == 510751 + 3000`.
  - `stripsServerFieldsAndSetsCardId`: no `createdAt`/`updatedAt`/`userId`/`deleted`; `cardId == "card1"`.
  - `appendsToEmptyPlaylist`: card `{"title":"X"}` → `content.chapters` has 2 chapters, overlay labels `"1"`,`"2"`, `metadata.media.duration == 70`.
  - `normalizedIgnoresCaseAndWhitespace`: `normalized("  Fanfare60 ") == normalized("fanfare60")`.
  - `PlaylistFinderTests`: cards `[("c1","JoJo ThanksGiving"),("c2","Bedtime"),("c3","Bedtime")]`: `find("c2")` → c2; `find(" JoJo ThanksGiving ")` → c1; `find("jojo thanksgiving")` → throws `playlistNotFound`; `find("Bedtime")` → throws `playlistAmbiguous` with c2, c3; a card whose title is `"c1"` loses to the card with id `c1`.
  - `PlaylistBackupTests.writesPrivateFile`: into a temp dir, `now` = 2026-12-01 10:20:30 UTC → file `card1-20261201T102030.json` (UTC), POSIX permissions `0600`, contents decode to the input value; creates the directory if missing.
  - `SpoolErrorMessageTests` (new file `Tests/SpoolKitTests/SpoolErrorMessageTests.swift`): message for each of the four new cases equals the exact strings above.
- [ ] **Step 2: Run** `swift test --filter "PlaylistAppenderTests|PlaylistFinderTests|PlaylistBackupTests|SpoolErrorMessageTests"` → FAIL.
- [ ] **Step 3: Implement** the three types, `SpoolPaths.backups`, and the error cases. Backup timestamp uses a UTC `DateFormatter` with `yyyyMMdd'T'HHmmss`; write atomically then set `0600` (reuse the phase 1 atomic-write helper if one fits).
- [ ] **Step 4: Run** the same filter → PASS.
- [ ] **Step 5: Commit** `feat: append chapters to playlist JSON; find playlist by title or ID; backups`

### Task 3: Pipeline target and events (shape only)

**Files:**
- Modify: `Sources/SpoolKit/Pipeline/AddPipeline.swift`, `Sources/SpoolKit/Pipeline/PipelineEvent.swift`, `Sources/SpoolKit/System/LiveEnvironment.swift`
- Test: `Tests/SpoolKitTests/Pipeline/AddPipelineTests.swift`

**Interfaces:**
- Produces:
  - `public enum AddTarget: Sendable, Equatable { case new(title: String), existing(query: String) }`
  - `AddOptions` gains `public var target: AddTarget`; new init `init(urls: [String], target: AddTarget, dryRun: Bool, maxMinutes: Int = DurationCap.defaultMinutes)`. The existing `init(urls:title:dryRun:maxMinutes:)` stays and sets `.new(title:)`; `title` becomes a computed property returning the new title or the query.
  - `AddPipeline` inits gain `backupRoot: URL` (last parameter, after `tempRoot`); `LiveEnvironment.addPipeline()` passes `paths.backups`; the live test constructor call is updated.
  - New `PipelineEvent` cases: `foundPlaylist(title: String, cardId: String, chapters: Int)`, `skippedDuplicate(title: String)`, `dryRunAppendPlan(title: String, existing: [String], adding: [VideoInfo])`, `updating(title: String)`, `updated(cardId: String, added: Int, total: Int)`.
- Refactor only: extract phase 1's per-video download → upload → transcode loop into `private func transcodeAll(_ videos: [VideoInfo], yoto: YotoClient, in dir: URL, emit:) async throws -> [TranscodedTrack]` (same `step` wrapping). Until Task 4, a `.existing` target throws `SpoolError.nothingToAdd`.

- [ ] **Step 1:** Update `AddPipelineTests` call sites for the new `backupRoot` parameter; add `newTargetUnchanged`: `AddOptions(urls:[u], target: .new(title: "T"), dryRun: false)` produces the same event sequence and `POST /content` body as the existing happy-path test.
- [ ] **Step 2: Run** `swift test --filter AddPipelineTests` → FAIL (compile).
- [ ] **Step 3: Implement** the shape changes and the extraction. All existing tests keep passing unchanged except for the added parameter.
- [ ] **Step 4: Run** `swift test` → PASS (whole suite; live test skipped).
- [ ] **Step 5: Commit** `refactor: pipeline target and append events`

### Task 4: Append flow in the pipeline

**Files:**
- Modify: `Sources/SpoolKit/Pipeline/AddPipeline.swift`
- Test: `Tests/SpoolKitTests/Pipeline/AddPipelineAppendTests.swift`

**Interfaces:**
- Consumes: Tasks 1–3.
- Produces: `.existing(query:)` behaviour, in this order:
  1. Validate/dedupe URLs as phase 1. `yoto = try makeYoto()` (also for dry run).
  2. `listMine()` → `PlaylistFinder.find` → `getContent(cardId)`; emit `.foundPlaylist(title:cardId:chapters:)` (title from `CardSummary`).
  3. Resolve every URL (`.resolving`/`.resolved`), then cap-check every video.
  4. Duplicate rule (Global Constraints) against the playlist's chapter titles plus titles already chosen; emit `.skippedDuplicate(title:)` per skip. None left → throw `SpoolError.nothingToAdd`.
  5. Dry run: emit `.dryRunAppendPlan(title:existing:adding:)` and return — no download, upload or POST.
  6. `transcodeAll` in a per-run temp dir (cleaned up on every path).
  7. Re-read: `fresh = getContent(cardId)`; drop any new track whose normalized title is now in `chapterTitles(fresh)` (emit `.skippedDuplicate`); none left → `nothingToAdd`.
  8. `backup = PlaylistBackup.write(fresh, cardId:, to: backupRoot, now: Date())`; `updated = PlaylistAppender.append(tracks, to: fresh, cardId:)`; emit `.updating(title:)`; `updateContent(updated)` wrapped in `step("Updating playlist", title)`.
  9. Verify: `after = getContent(cardId)`; if `chapterKeys(after) != chapterKeys(updated)` throw `verifyFailed(cardId:backup: backup.path)`.
  10. Emit `.updated(cardId:added: tracks.count, total: chapterKeys(updated).count)`.
- No cover upload for `.existing`.

- [ ] **Step 1: Write failing tests** (FakeHTTPClient queue in call order; fixture `content_existing.json`; `content_mine.json` extended inline or a new inline mine response containing `card1`/`MY test card`)
  - `appendsAndVerifies`: one new video → requests in order: `GET /content/mine`, `GET /content/card1`, upload URL, PUT, transcode poll, `GET /content/card1`, `POST /content`, `GET /content/card1` (returning the posted body). POST body has 4 chapters, first 3 identical to fixture; final event `.updated(cardId: "card1", added: 1, total: 4)`; one backup file exists in `backupRoot`.
  - `appendsToFreshCopy`: second `GET /content/card1` returns the fixture with an extra chapter `"Added In App"` → POST body's chapters are the 4 fresh ones plus the new one (5), in that order.
  - `skipsDuplicatesCaseInsensitively`: videos titled `"fanfare60 "` and `"New"` and a second URL also titled `"new"` → events include `.skippedDuplicate("fanfare60 ")` and `.skippedDuplicate("new")`; only one upload; POST has 4 chapters.
  - `allDuplicatesWritesNothing`: only video is `"Fanfare60"` → throws `nothingToAdd`; no upload request, no POST, no backup.
  - `oneFailingVideoWritesNothing`: second of two videos fails to download → error thrown; no POST, no backup; temp dir removed.
  - `verifyMismatchFails`: final GET returns the fixture unchanged (3 chapters) → throws `verifyFailed` whose `backup` path exists on disk.
  - `existingDryRunShowsPlan`: dry run → events end with `.dryRunAppendPlan(title: "MY test card", existing: ["BabyElephantWalk60","Fanfare60","CantinaBand3"], adding: [video])`; no download, upload or POST.
  - `existingDryRunNeedsSignInBeforeYtDlp`: `makeYoto` closure throws `SpoolError.notSignedIn` → stream throws `notSignedIn`; `FakeProcessRunner` recorded zero calls.
  - `notFoundStopsBeforeYtDlp`: `--to "Nope"` → throws `playlistNotFound("Nope")`; zero process calls.
- [ ] **Step 2: Run** `swift test --filter AddPipelineAppendTests` → FAIL.
- [ ] **Step 3: Implement** the flow above.
- [ ] **Step 4: Run** `swift test` → PASS.
- [ ] **Step 5: Commit** `feat: add tracks to an existing playlist`

### Task 5: CLI `--to` and output

**Files:**
- Modify: `Sources/SpoolCLI/Commands/Add.swift`, `Sources/SpoolCLI/EventPrinter.swift`
- Test: `Tests/SpoolCLITests/ParsingTests.swift`, `Tests/SpoolCLITests/EventPrinterTests.swift`

**Interfaces:**
- Consumes: `AddTarget`, new `PipelineEvent` cases.
- Produces:
  - `Add`: `--new <title>` becomes optional; new `@Option(name: .customLong("to"), help: ArgumentHelp("Playlist title or card ID to add to.", valueName: "playlist")) var to: String?`. `validate()`: both given → `ValidationError("Give either --new or --to, not both.")`; neither → `ValidationError("Give --new \"<title>\" to make a playlist or --to <playlist> to add to one.")`. Abstract: `"Make a new playlist, or add to one, from YouTube videos."`
  - `EventPrinter(title:)` unchanged; lines (exact copy):
    - `.foundPlaylist(t, id, n)` → `Found playlist "<t>" (<id>, <n> tracks)` (`1 track` when n == 1)
    - `.skippedDuplicate(t)` → `Skipping "<t>": already on the playlist`
    - `.updating(t)` → `Updating playlist "<t>"…`
    - `.updated(id, added, total)` → `Added <added> track(s) to "<title>" (<id>). It now has <total> tracks.` (`track`/`tracks` by count)
    - `.dryRunAppendPlan(t, existing, adding)` → `Plan for "<t>":`, `  Already on it (<existing.count>):`, each `    <i>. <title>`, `  Adding (<adding.count>):`, each `    <i>. <title> (<m:ss>)` numbered continuing from `existing.count + 1`, then `Dry run: nothing was uploaded or changed.`

- [ ] **Step 1: Write failing tests**
  - Parsing: `add a --to "JoJo ThanksGiving"` → `to == "JoJo ThanksGiving"`, `title == nil`; `add a --new X --to Y` → validation error; `add a` → validation error; existing `add a b --new "Bedtime"` test still passes.
  - EventPrinter: one test per new line above with exact strings, including the singular/plural cases and the dry-run block for existing `["A","B"]` adding one 1:05 video titled `"C"` → contains `    3. C (1:05)`.
- [ ] **Step 2: Run** `swift test --filter "ParsingTests|EventPrinterTests"` → FAIL.
- [ ] **Step 3: Implement**; `run()` builds `AddOptions(urls:target:dryRun:maxMinutes:)` from whichever flag is set; `EventPrinter(title:)` gets the `--new` title or the `--to` value.
- [ ] **Step 4: Run** `swift test` → PASS; `swift run spool add --help` shows `--to <playlist>`.
- [ ] **Step 5: Coverage check:** `swift test --enable-code-coverage` then the phase 1 `xcrun llvm-cov report …` command → SpoolKit line coverage ≥ 70%.
- [ ] **Step 6: Commit** `feat: spool add --to`

### Task 6: Live test, README, spec as-built

**Files:**
- Modify: `Tests/SpoolLiveTests/LiveAddTests.swift`, `README.md`, `docs/superpowers/specs/2026-12-01-add-to-playlist-design.md` (append "As built" notes)

**Interfaces:**
- Consumes: everything above; `YotoClient.deleteContent` (internal, `@testable`).

- [ ] **Step 1: Write the test** `@Test(.enabled(if: YOTO_LIVE == "1")) func appendAddsChapterKeepingFirst()`: needs `SPOOL_LIVE_VIDEO` and `SPOOL_LIVE_VIDEO_2` (fail clearly if unset). Creates `[spool test] <ISO8601>` with video 1 via `.new`, records chapter 1 from `getContent`; runs `.existing(query: cardId)` with video 2; asserts `getContent` now has 2 chapters, chapter 1 `==` the recorded one, and `.updated(added: 1, total: 2)` was emitted. Cleanup as the existing live test: always delete the created card; record a failure naming the card ID if delete fails. Uses one `TokenManager` for everything.
- [ ] **Step 2: Run** `swift test --filter SpoolLiveTests` without `YOTO_LIVE` → both live tests skipped.
- [ ] **Step 3: README:** add `spool add <url...> --to "JoJo ThanksGiving"` (and `--to <cardId>`, `--dry-run`) to Usage with one line each; note backups live in `~/Library/Application Support/spool/backups/`; add `SPOOL_LIVE_VIDEO_2` to the live-test command.
- [ ] **Step 4: Spec:** append an "As built" section listing any deviations from this plan.
- [ ] **Step 5: Commit** `test: live append test; docs for --to`
- [ ] **Step 6 (author):** `YOTO_LIVE=1 SPOOL_LIVE_VIDEO=<url> SPOOL_LIVE_VIDEO_2=<url> swift test --filter SpoolLiveTests` → PASS; then `spool add <url> --to "JoJo ThanksGiving" --dry-run`, then for real.
