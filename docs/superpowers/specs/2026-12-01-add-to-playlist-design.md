# spool — Add tracks to an existing playlist (Design)

Date: 2026-12-01 · Builds on: `docs/superpowers/specs/2026-11-27-spool-design.md` (phase 1, merged to `main`) · Branch: `add-tracks-to-playlist`

## Intent

Yoto cards cost money, so one card should carry a growing playlist, not one video. Phase 1 could only create a *new* playlist from a batch of videos. This phase lets the author add more YouTube videos to a playlist they already have (e.g. "JoJo ThanksGiving") as they find them, keeping the same card ID so the physical card stays linked. This was always the planned next phase; phase 1 was the proof of concept.

## Goals

- `spool add <url...> --to <playlist>` appends one chapter per video to the end of an existing MYO playlist on the author's account.
- Everything already on the playlist survives unchanged: chapters, tracks, icons, cover, description, settings, and any field spool does not know about.
- The card ID does not change; no relinking in the Yoto app.
- Same failure guarantee as phase 1: if any new video fails, the playlist is not touched.

## Non-goals

- Removing, reordering or renaming chapters; editing titles, covers or icons of an existing playlist.
- `sync` with a YouTube playlist (later phase).
- Changing the cover of an existing playlist.
- Adding to playlists the author doesn't own.

## Anti-goals

- Losing anything already on the card — the main risk, since Yoto's update overwrites the whole playlist.
- Writing to the wrong playlist (ambiguous or fuzzy title match).
- Re-downloading or re-uploading tracks already on the playlist.

## Constraints

- Everything in the phase 1 spec's Constraints still applies (Swift 6.2, strict concurrency, SpoolKit/CLI split, no new dependencies, client ID never committed, tests offline by default).
- **Yoto API facts (docs + an author-supplied real response):**
  - There is no append call. `POST /content` with a `cardId` in the body "updates existing content" / "overwrite[s] an existing card"; replace-vs-merge is undocumented, so we send the whole playlist.
  - `GET /content/{cardId}` returns the playlist. Existing tracks come back as `trackUrl: "yoto:#<sha>"` (same form we write), so they can be sent back untouched. Do not pass `playable=true` (that returns signed URLs).
  - Real responses carry fields spool never sets: `content.playbackType`, `content.config.resumeTimeout`, `metadata.description`, `metadata.creators`, per-chapter `ambient`, `availableFrom`, `defaultTrackAmbient`, `defaultTrackDisplay`, per-track `uid`, nulls for `display.icon16x16`, plus server fields `createdAt`, `updatedAt`, `userId`, `deleted`.
  - Existing chapter/track keys are random strings (e.g. `PmeUAfNAu`), not `01`, `02`.
  - Reading worked with the current scopes (`user:content:manage offline_access`); confirm on the live run.

## Approaches

1. **Raw round trip — chosen.** Read the playlist as untyped JSON, keep every field exactly as returned, append new chapter objects to `content.chapters`, update `metadata.media` totals, and POST the whole object back with its `cardId`. Safe against fields spool doesn't model.
2. **Typed round trip.** Decode into spool's own models and rebuild. Cleaner code, but silently drops every unmodelled field. Rejected: violates the main anti-goal.
3. **Fresh playlist each time** with old + new videos. Re-downloads everything and produces a new card ID that must be relinked. Rejected.

## Decided by the author

- Approach 1.
- Command: `spool add <urls...> --to "JoJo ThanksGiving"`. `--to` takes a playlist title (as `spool ls` shows it) or a card ID. Exactly one of `--to` / `--new` is required.
- If two playlists share the title, stop and list both (title + card ID) so the author can rerun with the card ID.
- A video already on the playlist is skipped with a note.
- `--dry-run` shows the current chapters plus what would be added, without uploading or writing.
- After saving, spool reads the playlist back to confirm the old chapters are still there.

## Design

### Flow (`--to`)

1. Validate as phase 1 (non-empty URLs, de-duplicated; `--max-minutes`).
2. **Find the playlist:** `GET /content/mine`. If `--to` equals a `cardId` in that list exactly, use it (a card ID not in the author's own list is never fetched — ownership guard; a card ID match wins over a title match). Otherwise match titles exactly (after trimming whitespace; case-sensitive). Zero matches → error naming the title and suggesting `spool ls`. Two or more → error listing each title + card ID.
3. **Read it:** `GET /content/{cardId}` → raw JSON. Keep the `card` object (the docs wrap the response in `{"card": …}`; accept an unwrapped object too).
4. **Resolve all URLs** (yt-dlp info) and cap-check all, as phase 1.
5. **Skip duplicates:** a video is "already on the playlist" if an existing chapter's title equals the video's title after trimming whitespace, case-insensitively (spool writes chapter title = video title). A chapter renamed in the Yoto app won't match, so that video would be added again — accepted; there is no field on the chapter to carry the YouTube video ID safely. Skipped videos emit a note. If nothing is left, stop with "Nothing to add" and do not write.
6. **Dry run** stops here. Unlike `--new --dry-run`, `--to --dry-run` needs sign-in (it reads the playlist); without it, it fails fast with "Not signed in" before any yt-dlp work. It prints: playlist title, existing chapters (numbered), then the videos to add and those skipped.
7. **Download → upload → transcode** each remaining video sequentially (reuse phase 1 code unchanged).
8. **Re-read, then append.** Downloads can take minutes, so just before writing spool reads the playlist again (`GET /content/{cardId}`) and appends to that fresh copy, so edits made in the Yoto app meanwhile aren't overwritten. Duplicates are re-checked against the fresh copy. It writes a backup of that fresh copy to `~/Library/Application Support/spool/backups/<cardId>-<timestamp>.json` (0600) before the POST. Append one chapter per new track to `content.chapters`, in URL order. Chapter/track shape as phase 1 (default icon, `type: audio`, `trackUrl: yoto:#<sha>`). New keys: random, unique against all existing chapter and track keys (builder picks the generator). `overlayLabel` continues the existing numbering where existing labels are numeric, else uses the new chapter's position.
9. **Update totals:** `metadata.media.duration` and `fileSize` = sums over all chapters' tracks after appending (a track missing `duration`/`fileSize` counts as 0; `metadata.media` is created if absent) (recomputed, not incremented, so a stale total self-heals); `readableFileSize` as phase 1 if present.
10. **Strip server-owned fields** before POST: `createdAt`, `updatedAt`, `userId`, `deleted` (builder may keep others if the live run shows they're required/harmless). Ensure `cardId` is set.
11. **POST /content** with the whole object.
12. **Verify:** `GET /content/{cardId}` again; every chapter key from the fresh copy must still be present, in order, followed by the new ones. If not, fail loudly with the card ID and the backup path. No automatic restore: re-POSTing after an unexplained mismatch could make things worse; the author decides.
13. Print the card ID and the new chapter count.

### Code shape (builder's call, recorded)

- `YotoClient.getContent(cardId:) -> JSONValue` and `updateContent(_ card: JSONValue)` (or reuse `createContent`'s path with a raw body). `listMine()` already exists.
- A small `JSONValue` enum (object/array/string/number/bool/null) in SpoolKit that round-trips arbitrary JSON without loss, including `null`s and key order not mattering. Numbers keep integer vs floating form.
- `PlaylistAppender` (pure): takes existing card JSON + `[TranscodedTrack]` → updated card JSON. Owns key generation, overlay labels, totals and field stripping. Heavily unit-tested with the author's real response shape as a fixture (identifiers replaced).
- `AddPipeline` gains a target: `.new(title)` or `.existing(query)`. Shared steps stay shared; cover upload only for `.new`.
- New events: `.foundPlaylist(title:cardId:existingChapters:)`, `.skippedDuplicate(title:)`, `.updating(title:)`, `.updated(cardId:added:total:)`; dry-run plan event carries existing chapter titles.
- New errors: `playlistNotFound(query)`, `playlistAmbiguous([CardSummary])`, `nothingToAdd`, `verifyFailed(cardId)`.
- CLI: `Add` gets `--to`; validation enforces exactly one of `--new`/`--to`.

### Testing

- Swift Testing, offline, fakes as phase 1.
- `JSONValue`: round-trips the fixture byte-for-byte equivalent (decode → encode → decode equals), nulls preserved.
- `PlaylistAppender`: unknown fields preserved; existing chapters unchanged and in order; new chapters appended; keys unique; totals recomputed; server fields stripped; works with zero existing chapters.
- Target resolution: exact card ID, exact title, not found, ambiguous.
- Pipeline: duplicates skipped; all duplicates → nothing written; one failing video → no POST; verify mismatch → `verifyFailed`; dry run → no download/upload/POST.
- CLI parsing: `--to` and `--new` mutually exclusive; one required.
- Live test (opt-in, author runs): create a `[spool test]` playlist with one clip, append a second clip with `--to <cardId>`, assert two chapters with the first unchanged, delete it.

## Open questions (resolved during build / live run)

- Does `POST /content` with `cardId` fully replace chapters? (Expected yes; the verify step and live test confirm.)
- Does Yoto reject any echoed field (e.g. `cardId` inside body vs server fields)? Strip list adjusts from the live run.
- A `spool restore <backup>` command, if a verify failure ever happens in practice (not in this phase).

## Left to the builder

- Key generator, overlay-label rule details, exact output wording.
- Backup retention (none in this phase; files are small).

## Builder check — calls made (2026-12-01)

A reviewer read this doc as a builder would. Their questions were settled as the builder's calls, now written into the flow above:
- `--to --dry-run` needs sign-in (it must read the playlist); `--new --dry-run` stays offline.
- Fixture: the author's real response, anonymised, is at `Tests/SpoolKitTests/Fixtures/content_existing.json` (wrapped in `{"card": …}` per the docs). Missing track `duration`/`fileSize` count as 0.
- Duplicate match is trimmed and case-insensitive; renamed chapters aren't detected.
- Backup is written before every update; its path is printed on verify failure; no auto-restore.
- The playlist is re-read just before writing and the append applies to that fresh copy.
- `--to` only ever targets a playlist in the author's own `/content/mine` list; a card ID match wins over a title match.

## As built (2026-12-01)

Built on `add-tracks-to-playlist` from `docs/superpowers/plans/2026-12-01-add-to-playlist.md`. Deviations and calls:

- New chapters' `overlayLabel` is always the chapter's position in the final list (equals "continue the numbering" for spool-made playlists, and is the spec's fallback otherwise).
- Reading the playlist (`spool ls` lookup, `GET /content/{id}`) is not wrapped as a named step, so "Not signed in" and HTTP errors read as they are.
- Duplicate titles within the same batch are skipped too, not only titles already on the playlist.
- A failed check after saving reports the card ID and backup path; no automatic restore.
- Still to confirm on the live run (`SPOOL_LIVE_VIDEO` + `SPOOL_LIVE_VIDEO_2`): that `POST /content` with `cardId` fully replaces chapters, and that Yoto accepts the echoed fields after the four server fields are stripped.
- **Live finding:** reads failed with `HTTP 403: User does not have required scope(s): 'user:content:view', 'family:library:view'`. Sign-in now requests `user:content:view user:content:manage family:library:view offline_access`; the dashboard client needs the same scopes, and existing tokens must be replaced with `spool auth login`.
