# spool — Design

Date: 2026-11-27 · Source plan: `~/Downloads/Yoto YouTube CLI Build Plan.md`

## Intent

`spool` is a personal macOS command-line tool that turns YouTube videos into Yoto Make-Your-Own (MYO) playlists on the author's own Yoto account. It replaces Louis, the existing tool, which is currently broken (auth changes are a likely cause: Yoto moved apps to scoped clients by end of June 2026 and deprecated device-code login).

The user is the author, at a terminal. A Mac app for family members may come later and must reuse the same library without a rewrite.

## Goals

- `spool add <url...> --new "Title"` downloads one or more YouTube videos, uploads them to Yoto, and creates a new MYO playlist that plays on a Yoto player.
- Sign-in with Yoto's loopback PKCE flow; tokens survive restarts and refresh without re-login.
- All Yoto/YouTube logic lives in a library (`SpoolKit`) that a future SwiftUI app can import unchanged.
- Moderate, meaningful test coverage with Swift Testing (target ≈70% line coverage on `SpoolKit`).

## Non-goals (for now)

- Adding to or updating existing cards (`--to <cardId>`), and `sync` of a YouTube playlist. Deferred to a later phase; phase 1 never writes to an existing card.
- The Mac app.
- Per-track custom icons, splitting long files, loudness normalisation, trimming, download caching.
- Bundling yt-dlp or ffmpeg.
- Distribution, Yoto app verification, notarization, App Sandbox.

## Anti-goals

- Anything that could touch content on another user's account or card.
- A name, icon or wording that could be mistaken for an official Yoto product.
- Hammering the Yoto API (parallel bulk uploads, tight polling loops).
- A design where losing a race during token refresh locks the user out.
- Tests that hit the network or need a Yoto account by default.

## Constraints

- **Platform:** macOS, Swift 6.2 toolchain, Swift 6 language mode with strict concurrency.
- **Dependencies:** `swift-argument-parser` (CLI target only). The library uses Foundation, CryptoKit, Network, Security only.
- **External tools:** `yt-dlp` and `ffmpeg` on `PATH` (Homebrew). Not currently installed on the dev machine.
- **Yoto API** (docs at yoto.dev):
  - Public PKCE client registered at dashboard.yoto.dev, no client secret. Redirect `http://127.0.0.1:8787/callback`. Scopes `user:content:manage offline_access`.
  - Refresh tokens are single-use: the new token must be persisted before it is used.
  - Upload per audio file: `GET /media/transcode/audio/uploadUrl` → `PUT` file to signed URL with matching `Content-Type` → poll `/media/upload/{uploadId}/transcoded` until `transcodedSha256` → reference as `yoto:#<sha256>`.
  - `POST /content` creates the playlist. Every chapter needs `display.icon16x16`.
  - Linking a playlist to a physical card happens in the Yoto app, not via API.
- **Terms:** own family account only; content suitable for under-13s; no AI training on API content; never publish tokens or the client ID.

## Approaches considered

1. **Swift package: `SpoolKit` library + thin `spool` CLI target — chosen.** Logic is testable without the CLI and is reused by the Mac app later. Costs a little more upfront structure (protocols for HTTP and subprocesses).
2. **Single CLI target, split later.** Faster first week, but entangles logic with argument parsing, makes testing harder, and forces a refactor before the app. Rejected: works against the plan's no-rewrite goal.
3. **Shell-script spike first (curl + yt-dlp), then Swift.** Proves the API in an afternoon, but the live smoke test in approach 1 answers the same questions with code that's kept. Rejected.

## Decided by the user

- Swift, library-first, CLI now, Mac app later.
- Primary user: the author at a terminal.
- Swift Testing for tests, moderate coverage.
- Phase 1 scope: the path of least resistance — new playlists from one-off videos; merge/sync later.
- Name: `spool` (library `SpoolKit`). Repo folder stays `yoto_cli`.
- The author is registering the Yoto public client at dashboard.yoto.dev now (redirect `http://127.0.0.1:8787/callback`). The plan should front-load work that doesn't need it.
- The live test cleans up after itself: it deletes the playlist it created.

## Design

### Package layout

```
Package.swift
Sources/
  SpoolKit/
    Auth/        PKCE, loopback listener, TokenStore, TokenManager (actor)
    Yoto/        YotoClient, request/response models, content builder
    Media/       YouTubeDownloader (yt-dlp), probing (ffprobe)
    Pipeline/    AddPipeline: download → upload → poll → create, progress events
    System/      HTTPClient & ProcessRunner protocols + live implementations
  spool/         ArgumentParser commands, terminal progress output
Tests/
  SpoolKitTests/ unit tests + JSON fixtures
  SpoolLiveTests/ opt-in end-to-end test (YOTO_LIVE=1)
```

### Commands (phase 1)

| Command | Behaviour |
| --- | --- |
| `spool auth login` | Loopback PKCE: open browser, receive code on `127.0.0.1:8787`, exchange, store tokens |
| `spool auth status` / `logout` | Show signed-in state and token expiry / delete stored tokens |
| `spool ls` | List own playlists (`GET /content/mine`): title and cardId |
| `spool add <url...> --new "Title" [--dry-run]` | Run the pipeline and print the new cardId |
| `spool doctor` | Check yt-dlp/ffmpeg presence and version; report an outdated yt-dlp with the update command |

### Key behaviours

- **Client ID (builder's call, recorded):** read from `~/Library/Application Support/spool/config.json`, written by `spool auth login` on first run (prompting for the ID); the `SPOOL_CLIENT_ID` environment variable overrides it. Never committed to the repo; CI builds and runs unit tests without it. `doctor` and `auth status` report clearly when it is missing.
- **Loopback port (builder's call, recorded):** fixed at 8787 to match the registered redirect. If the port is busy, fail with a clear error; no fallback port, since an unregistered redirect fails at consent.
- **Tokens:** stored in the Keychain; if Keychain access fails for the unsigned binary, fall back to a `0600` JSON file in `~/Library/Application Support/spool/`. `TokenManager` is an `actor`; refresh writes the new token atomically before returning it, and concurrent callers share one in-flight refresh.
- **Content shape:** one chapter per video, one track per chapter, default MYO icon, chapter title = video title. Cover: playlist cover from the first video's thumbnail via `POST /media/coverImage/user/me/upload?autoconvert=true`.
- **Uploads:** sequential. Transcode polling uses backoff (start 500 ms, cap a few seconds) with a ceiling scaled to file duration.
- **Progress:** the pipeline emits an `AsyncStream<PipelineEvent>`; the CLI renders it as lines, the future app as UI.
- **Failure:** if any track fails, no playlist is created; already-downloaded temp files are cleaned up. Errors name the failed step and video.
- **`--dry-run`:** resolves video titles and durations and prints the playlist that would be created, without uploading.
- **Safeguard:** a default duration cap per video (overridable flag) as a cheap guard on what goes onto a child's card.

### Testing

- Swift Testing (`@Test`, `#expect`, parameterised tests) throughout.
- No network or subprocesses in unit tests: `HTTPClient` and `ProcessRunner` fakes replay recorded fixtures.
- Highest-value targets: PKCE verifier/challenge, callback parsing, TokenManager refresh (including concurrent refresh and crash-safety ordering), content JSON building, poll backoff and timeout, yt-dlp JSON/output parsing, pipeline orchestration and failure handling.
- Coverage measured with `swift test --enable-code-coverage`; target ≈70% for `SpoolKit`. The CLI target gets argument-parsing tests only.
- `SpoolLiveTests` (skipped unless `YOTO_LIVE=1`) runs the full `add --new` against the real account with a short clip, and is the first milestone. It titles the playlist `[spool test] <timestamp>` and deletes it afterwards (also on failure), via a `deleteContent(cardId:)` call in `YotoClient`. The delete is guarded: it only accepts the cardId returned by that same run, and is not exposed as a CLI command in phase 1.
- CI: GitHub Actions on macOS running `swift test` (unit tests only), if the repo is pushed.

## Open questions (resolved during build, not by the user)

- Yoto's track length and file-size limits (affects when splitting becomes necessary).
- Whether the cover `imageUrl` parameter accepts a YouTube thumbnail URL directly (otherwise download and upload the image).
- Whether `POST /content` with a `cardId` overwrites or merges (needed only for the later add-to-existing phase).
- The exact delete-content endpoint (likely `DELETE /content/{cardId}`; confirm on the endpoint reference).

## Left to the builder

- Exact phase breakdown and milestones after the live smoke test.
- Audio format handed to Yoto (yt-dlp best audio vs ffmpeg re-encode), based on what the upload endpoint accepts.
- Default duration cap value, temp-file location, and terminal output formatting.
- Fixture recording approach.
