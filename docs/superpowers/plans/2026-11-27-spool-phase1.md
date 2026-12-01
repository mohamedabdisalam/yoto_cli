# spool Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A `spool` CLI that signs in to Yoto with loopback PKCE and turns one or more YouTube videos into a new MYO playlist (`spool add <url...> --new "Title"`).

**Architecture:** One Swift package. `SpoolKit` (library) holds auth, the Yoto client, the yt-dlp driver and the add pipeline, and talks to the outside world only through `HTTPClient` and `ProcessRunner` protocols so every unit test runs on fakes. `spool` (executable) is a thin `swift-argument-parser` front-end that renders the pipeline's `AsyncStream<PipelineEvent>`.

**Tech Stack:** Swift 6.2, Swift 6 language mode, Swift Testing, Foundation / CryptoKit / Network / Security, `swift-argument-parser` (CLI target only), external `yt-dlp` + `ffmpeg` on PATH.

**Spec:** `docs/superpowers/specs/2026-11-27-spool-design.md`

## Global Constraints

- Platform `.macOS(.v14)`; `swift-tools-version: 6.0`; Swift 6 language mode (strict concurrency) for all targets.
- `SpoolKit` imports only Foundation, CryptoKit, Network, Security. `swift-argument-parser` (`from: "1.5.0"`) is a dependency of the `spool` target only.
- No test touches the network or spawns a process unless it lives in `SpoolLiveTests` and `YOTO_LIVE=1` is set.
- The client ID never appears in the repo, fixtures, logs or test output. Resolution: env `SPOOL_CLIENT_ID` overrides `~/Library/Application Support/spool/config.json` (`{"clientID": "..."}`).
- Auth: authorize `https://login.yotoplay.com/authorize`, token `https://login.yotoplay.com/oauth/token` (form-encoded), audience `https://api.yotoplay.com`, scope `user:content:manage offline_access`, redirect `http://127.0.0.1:8787/callback`, `code_challenge_method=S256`.
- API base `https://api.yotoplay.com`. Uploads are sequential. Default chapter/track icon `yoto:#aUm9i3ex3qqAMYBv-i-O-pYMKuMJGICtR3Vhf289u2Q`.
- Refresh tokens are single-use: the new `TokenSet` is persisted before any caller receives the new access token.
- Phase 1 never writes to an existing card. `deleteContent` exists only for the live test and is not a CLI command.
- Never use "yoto" in the product name or user-facing branding; the tool is `spool`.

## Review Focus

1. **Port 8787 already in use** → `auth login` fails immediately with "Port 8787 is in use; close the other program and retry." (no fallback port). Test in Task 3.
2. **User denies consent / state mismatch / callback missing `code`** → `auth login` exits with a clear error, stores nothing, and the browser tab shows a plain failure page. Test in Task 3.
3. **One video in a multi-URL `add` is private, removed or over the duration cap** → no playlist is created, no uploads are attempted after the failure, error names the URL and reason, temp files are deleted. Tests in Tasks 8 and 9.
4. **Transcode never finishes** (long video, Yoto backlog) → polling stops at the duration-scaled ceiling with "Yoto is still transcoding <title> after Ns", not an infinite loop. Test in Task 7.
5. **Refresh token already used / revoked** (crash or second terminal) → error says "Session expired, run `spool auth login`", stored tokens are left untouched for inspection, and concurrent callers all get the same error. Test in Task 5.

---

### Task 1: Package scaffold, system seams, CI

**Files:**
- Create: `Package.swift`, `.gitignore`, `.github/workflows/test.yml`
- Create: `Sources/SpoolKit/System/HTTPClient.swift`, `Sources/SpoolKit/System/ProcessRunner.swift`, `Sources/SpoolKit/System/SpoolPaths.swift`
- Create: `Sources/spool/Spool.swift` (root `AsyncParsableCommand`, no subcommands yet)
- Test: `Tests/SpoolKitTests/Support/FakeHTTPClient.swift`, `Tests/SpoolKitTests/Support/FakeProcessRunner.swift`, `Tests/SpoolKitTests/SystemTests.swift`, `Tests/SpoolKitTests/Fixtures/` (empty, registered as `.copy("Fixtures")` resource)

**Interfaces:**
- Produces:
  - `struct HTTPRequest: Sendable, Equatable { var method: String; var url: URL; var headers: [String: String]; var body: Data? }`
  - `struct HTTPResponse: Sendable { var status: Int; var headers: [String: String]; var body: Data }`
  - `protocol HTTPClient: Sendable { func send(_ request: HTTPRequest) async throws -> HTTPResponse }`
  - `struct URLSessionHTTPClient: HTTPClient` (live; no unit test)
  - `struct ProcessResult: Sendable { var exitCode: Int32; var stdout: Data; var stderr: Data }`
  - `protocol ProcessRunner: Sendable { func run(_ executable: String, _ arguments: [String]) async throws -> ProcessResult }` — `executable` is a bare name resolved on PATH; throws `SpoolError.toolMissing(name)` when not found.
  - `struct LiveProcessRunner: ProcessRunner`
  - `struct SpoolPaths: Sendable { let root: URL; var config: URL; var tokens: URL; var temp: URL; static let live: SpoolPaths }` — `live.root` = `~/Library/Application Support/spool`.
  - `enum SpoolError: Error, Equatable, CustomStringConvertible` — grows one case per task; this task adds `toolMissing(String)`.
  - Test support: `final class FakeHTTPClient: HTTPClient` with `enqueue(status:json:)`, `enqueue(status:body:)`, `var requests: [HTTPRequest]` (lock-protected); `FakeProcessRunner` with `stub(_ executable:, matching: ([String]) -> Bool, result:)` and `var calls`.

- [ ] **Step 1: Write failing tests** in `SystemTests.swift`: `fakeHTTPClientReplaysInOrderAndRecords` (two enqueued responses come back in order; `requests.count == 2`), `fakeHTTPClientThrowsWhenEmpty`, `spoolPathsLayout` (`SpoolPaths(root: tmp).tokens.lastPathComponent == "tokens.json"`, `config` → `config.json`, `temp` → `tmp/`).
- [ ] **Step 2: Run** `swift test` → fails to compile (types missing).
- [ ] **Step 3: Implement** the files above. `Package.swift`: products `spool` (executable) and `SpoolKit` (library); targets `SpoolKit`, `spool` (depends on SpoolKit + ArgumentParser), `SpoolKitTests` (resources `.copy("Fixtures")`), `SpoolLiveTests`; `swiftLanguageModes: [.v6]`. `.gitignore`: `.build/`, `.swiftpm/`, `*.xcodeproj`. CI: `macos-15` runner, `swift test --enable-code-coverage`.
- [ ] **Step 4: Run** `swift test` → PASS; `swift run spool --help` prints usage.
- [ ] **Step 5: Commit** `feat: scaffold spool package with HTTP and process seams`

### Task 2: PKCE and authorize URL

**Files:**
- Create: `Sources/SpoolKit/Auth/PKCE.swift`, `Sources/SpoolKit/Auth/AuthConfig.swift`
- Test: `Tests/SpoolKitTests/Auth/PKCETests.swift`

**Interfaces:**
- Produces:
  - `struct PKCE: Sendable { let verifier: String; let challenge: String; static func generate() -> PKCE; init(verifier: String) }` — verifier is 43–128 chars of base64url; challenge = base64url(SHA256(verifier)) without padding.
  - `struct AuthConfig: Sendable { let clientID: String; static let authorizeURL, tokenURL: URL; static let audience = "https://api.yotoplay.com"; static let scope = "user:content:manage offline_access"; static let redirectURI = "http://127.0.0.1:8787/callback"; static let port: UInt16 = 8787 }`
  - `func AuthConfig.authorizeURL(pkce: PKCE, state: String) -> URL`
  - `static func AuthConfig.randomState() -> String` (32 random bytes, base64url)

- [ ] **Step 1: Write failing tests**
  - `rfc7636Vector`: `PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"`
  - `generatedVerifierIsValid`: length in 43...128, only `[A-Za-z0-9-._~]`, two calls differ.
  - `authorizeURLHasAllParams`: query items equal exactly `audience`, `scope`, `response_type=code`, `client_id=test-client`, `code_challenge`, `code_challenge_method=S256`, `redirect_uri`, `state=abc`; host `login.yotoplay.com`, path `/authorize`.
- [ ] **Step 2: Run** `swift test --filter PKCETests` → FAIL (undefined).
- [ ] **Step 3: Implement** with `CryptoKit.SHA256` and `SecRandomCopyBytes`.
- [ ] **Step 4: Run** `swift test --filter PKCETests` → PASS.
- [ ] **Step 5: Commit** `feat: PKCE and authorize URL`

### Task 3: Loopback callback receiver

**Files:**
- Create: `Sources/SpoolKit/Auth/CallbackParser.swift`, `Sources/SpoolKit/Auth/LoopbackReceiver.swift`
- Test: `Tests/SpoolKitTests/Auth/CallbackTests.swift`

**Interfaces:**
- Produces:
  - `enum CallbackParser { static func parse(requestLine: String, expectedState: String) throws -> String }` — returns the `code`. Throws `SpoolError.authDenied(String)` when `error=` present (message from `error_description` or `error`), `.authStateMismatch`, `.authMissingCode`, `.authBadCallback` (path not `/callback`).
  - `final class LoopbackReceiver: Sendable { init(port: UInt16 = AuthConfig.port); func waitForCode(expectedState: String, timeout: Duration = .seconds(300)) async throws -> String }` — `NWListener` bound to `127.0.0.1` only; reads one request, replies `200 text/html` "Signed in — you can close this tab." or "Sign-in failed: <reason>", closes, stops listener. Throws `SpoolError.portInUse(UInt16)` on `EADDRINUSE`, `.authTimeout` on timeout.
  - New `SpoolError` cases: `authDenied(String)`, `authStateMismatch`, `authMissingCode`, `authBadCallback`, `portInUse(UInt16)`, `authTimeout`. `portInUse` description: `"Port 8787 is in use; close the other program and retry."` (with the actual port).

- [ ] **Step 1: Write failing tests**
  - Parser, parameterised: `"GET /callback?code=XYZ&state=s1 HTTP/1.1"` → `"XYZ"`; `"GET /callback?error=access_denied&error_description=User%20cancelled&state=s1 HTTP/1.1"` → `.authDenied("User cancelled")`; state `s2` → `.authStateMismatch`; no code → `.authMissingCode`; `"GET /favicon.ico HTTP/1.1"` → `.authBadCallback`.
  - `receiverReturnsCodeFromRealRequest`: start `LoopbackReceiver(port: 0-free-port)` (pick an ephemeral port via a helper), `URLSession.shared.data(from: http://127.0.0.1:<port>/callback?code=C&state=S)` → receiver returns `"C"`, response body contains "close this tab". (Local loopback only; allowed in unit tests.)
  - `receiverReportsPortInUse`: bind a second receiver to the same port while the first is listening → `.portInUse(port)`.
- [ ] **Step 2: Run** `swift test --filter CallbackTests` → FAIL.
- [ ] **Step 3: Implement.** Ignore requests that aren't `/callback` (e.g. favicon) by replying 404 and continuing to wait, rather than failing the login.
- [ ] **Step 4: Run** `swift test --filter CallbackTests` → PASS.
- [ ] **Step 5: Commit** `feat: loopback OAuth callback receiver`

### Task 4: Tokens, token storage and client-ID config

**Files:**
- Create: `Sources/SpoolKit/Auth/TokenSet.swift`, `Sources/SpoolKit/Auth/TokenStore.swift`, `Sources/SpoolKit/Auth/ClientIDResolver.swift`
- Test: `Tests/SpoolKitTests/Auth/TokenStoreTests.swift`, `Tests/SpoolKitTests/Auth/ClientIDTests.swift`

**Interfaces:**
- Produces:
  - `struct TokenSet: Codable, Sendable, Equatable { var accessToken: String; var refreshToken: String; var expiresAt: Date }`; `init(accessToken:refreshToken:) throws` reads `exp` from the JWT payload (base64url, no verification); throws `SpoolError.badToken` if unparsable. `func isExpired(now: Date, leeway: TimeInterval = 60) -> Bool`.
  - `protocol TokenStore: Sendable { func load() throws -> TokenSet?; func save(_ tokens: TokenSet) throws; func delete() throws }`
  - `struct FileTokenStore: TokenStore { init(url: URL) }` — writes via temp file + `replaceItemAt` (atomic), file mode `0600`, creates parent dir `0700`.
  - `struct KeychainTokenStore: TokenStore { init(service: String = "spool", account: String = "yoto-tokens") }` — generic password, JSON value. Not unit-tested (Keychain ACL prompts); covered by the live test.
  - `struct FallbackTokenStore: TokenStore { init(primary: TokenStore, fallback: TokenStore) }` — every op tries primary; on primary throw, uses fallback. `load` returns primary's value if non-nil, else fallback's.
  - `enum ClientIDResolver { static func resolve(environment: [String: String], configURL: URL) throws -> String; static func save(_ id: String, configURL: URL) throws }` — env `SPOOL_CLIENT_ID` (non-empty) wins; else `config.json` `clientID`; else throws `SpoolError.missingClientID`. `save` writes `0600`.
  - New `SpoolError` cases: `badToken`, `missingClientID` (description: `"No Yoto client ID. Run `spool auth login` or set SPOOL_CLIENT_ID."`).

- [ ] **Step 1: Write failing tests**
  - `tokenSetReadsJWTExp`: build JWT `header.<base64url({"exp":1900000000})>.sig` → `expiresAt == Date(timeIntervalSince1970: 1900000000)`; garbage → `.badToken`.
  - `isExpiredHonoursLeeway`: expires in 30s → expired with default leeway; in 120s → not.
  - `fileStoreRoundTripsAndIs0600`: save, load equal; `attributesOfItem[.posixPermissions] == 0o600`; delete → load nil.
  - `fallbackStoreUsesFallbackWhenPrimaryThrows` (fake throwing primary).
  - Client ID: env wins over file; file used when env missing or empty; neither → `.missingClientID`; `save` then `resolve` round-trips; test asserts no test output contains a real-looking ID (fixtures use `"test-client"` only).
- [ ] **Step 2: Run** `swift test --filter "TokenStoreTests|ClientIDTests"` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** same filter → PASS.
- [ ] **Step 5: Commit** `feat: token model, stores and client ID resolution`

### Task 5: TokenManager actor (exchange + single-flight refresh)

**Files:**
- Create: `Sources/SpoolKit/Auth/TokenManager.swift`
- Test: `Tests/SpoolKitTests/Auth/TokenManagerTests.swift`, fixtures `Fixtures/token_ok.json`, `Fixtures/token_invalid_grant.json`

**Interfaces:**
- Consumes: `HTTPClient`, `TokenStore`, `TokenSet`, `AuthConfig`.
- Produces:
  - `actor TokenManager { init(config: AuthConfig, http: HTTPClient, store: TokenStore, now: @Sendable @escaping () -> Date = Date.init) }`
  - `func exchange(code: String, pkce: PKCE) async throws -> TokenSet` — POST form `grant_type=authorization_code, client_id, code_verifier, code, redirect_uri`; saves then returns.
  - `func validAccessToken() async throws -> String` — loads; if not expired returns it; else refreshes (POST form `grant_type=refresh_token, client_id, refresh_token`). Concurrent callers await one shared `Task`. New TokenSet saved **before** the task completes. If the response omits `refresh_token`, keep the old one.
  - `func signOut() throws` (store.delete)
  - `func status() throws -> TokenSet?`
  - New `SpoolError` cases: `notSignedIn`, `sessionExpired` (description: `"Session expired, run `spool auth login`."`), `http(status: Int, body: String)`.

- [ ] **Step 1: Write failing tests**
  - `exchangeSendsFormAndSaves`: request body parses to exactly the five fields; `Content-Type: application/x-www-form-urlencoded`; store holds returned tokens.
  - `validTokenSkipsRefresh`: unexpired → zero HTTP requests.
  - `concurrentCallersShareOneRefresh`: expired token, 10 concurrent `validAccessToken()` → `http.requests.count == 1`, all get the new token.
  - `savesBeforeReturning`: recording store + fake HTTP; event log is `["http", "save"]` and the save happened before the first caller resumed.
  - `invalidGrantMapsToSessionExpired`: 403/400 with `{"error":"invalid_grant"}` → all callers throw `.sessionExpired`; store unchanged.
  - `noStoredTokens` → `.notSignedIn`.
- [ ] **Step 2: Run** `swift test --filter TokenManagerTests` → FAIL.
- [ ] **Step 3: Implement.** Hold `refreshTask: Task<TokenSet, Error>?` on the actor; clear it when it finishes.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: token manager with crash-safe single-flight refresh`

### Task 6: Playlist content builder

**Files:**
- Create: `Sources/SpoolKit/Yoto/ContentModels.swift`, `Sources/SpoolKit/Yoto/ContentBuilder.swift`
- Test: `Tests/SpoolKitTests/Yoto/ContentBuilderTests.swift`, fixture `Fixtures/content_two_tracks.json` (expected output)

**Interfaces:**
- Produces:
  - `struct TranscodedTrack: Sendable, Equatable { var title: String; var sha256: String; var duration: Int; var fileSize: Int; var channels: String; var format: String }`
  - `struct ContentRequest: Encodable, Sendable` mirroring the docs body: `title`, `content.chapters[]` (`key`, `title`, `overlayLabel`, `tracks[]` with `key`, `title`, `trackUrl`, `duration`, `fileSize`, `channels`, `format`, `type`, `overlayLabel`, `display.icon16x16`; chapter `display.icon16x16`), `metadata.media` (`duration`, `fileSize`, `readableFileSize`), optional `metadata.cover.imageL`. No `cardId` field in phase 1.
  - `enum ContentBuilder { static let defaultIcon = "yoto:#aUm9i3ex3qqAMYBv-i-O-pYMKuMJGICtR3Vhf289u2Q"; static func make(title: String, tracks: [TranscodedTrack], coverURL: URL?) -> ContentRequest }`

- [ ] **Step 1: Write failing tests**
  - `twoTracksMatchFixture`: encoded JSON (sorted keys) equals `content_two_tracks.json`.
  - `oneChapterPerTrack`: 12 tracks → 12 chapters, keys `"01"`…`"12"`, overlayLabels `"1"`…`"12"`, each chapter has exactly one track with the same key.
  - `trackUrlUsesSha`: `trackUrl == "yoto:#abc"`.
  - `metadataSums`: durations 60+90 → 150; fileSizes 1_048_576+524_288 → readableFileSize `1.5`.
  - `coverOmittedWhenNil`: no `cover` key in JSON.
- [ ] **Step 2: Run** `swift test --filter ContentBuilderTests` → FAIL.
- [ ] **Step 3: Implement.** `readableFileSize = (Double(total)/1_048_576 * 10).rounded() / 10`.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: build MYO content payload`

### Task 7: YotoClient

**Files:**
- Create: `Sources/SpoolKit/Yoto/YotoClient.swift`, `Sources/SpoolKit/Yoto/PollSchedule.swift`
- Test: `Tests/SpoolKitTests/Yoto/YotoClientTests.swift`, `Tests/SpoolKitTests/Yoto/PollScheduleTests.swift`, fixtures `upload_url.json`, `transcode_pending.json`, `transcode_done.json`, `cover_upload.json`, `content_created.json`, `content_mine.json`, `delete_ok.json`

**Interfaces:**
- Consumes: `HTTPClient`, `TokenManager.validAccessToken()`, `ContentRequest`, `TranscodedTrack`.
- Produces:
  - `protocol AccessTokenProvider: Sendable { func validAccessToken() async throws -> String }` (TokenManager conforms)
  - `struct CardSummary: Sendable, Equatable, Decodable { var cardId: String; var title: String }`
  - `struct YotoClient: Sendable { init(http: HTTPClient, tokens: AccessTokenProvider, sleep: @Sendable @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) }`
    - `func requestUploadURL() async throws -> (uploadURL: URL, uploadId: String)` — GET `/media/transcode/audio/uploadUrl`, decodes `upload.uploadUrl`, `upload.uploadId`.
    - `func putAudio(_ file: URL, to uploadURL: URL, contentType: String) async throws` — PUT, header `Content-Type` only, **no** Authorization.
    - `func waitForTranscode(uploadId: String, title: String, schedule: PollSchedule) async throws -> TranscodedTrack` — GET `/media/upload/{id}/transcoded?loudnorm=false` until `transcode.transcodedSha256` exists; maps `transcode.transcodedInfo.{duration,fileSize,channels,format}`; throws `SpoolError.transcodeTimeout(title: String, seconds: Int)`.
    - `func uploadCover(imageData: Data, contentType: String) async throws -> URL` — POST `/media/coverImage/user/me/upload?autoconvert=true&coverType=default`, returns `coverImage.mediaUrl`.
    - `func createContent(_ request: ContentRequest) async throws -> String` — POST `/content`, returns created `cardId` (decode from `card.cardId`; confirm shape in Step 0).
    - `func listMine() async throws -> [CardSummary]` — GET `/content/mine`, `cards[]`.
    - `func deleteContent(cardId: String) async throws` — DELETE `/content/{cardId}`; not exposed in CLI.
    - Non-2xx → `SpoolError.http(status:body:)`; 401 → one retry after forcing refresh is **not** needed in phase 1 (TokenManager leeway covers it).
  - `struct PollSchedule: Sendable { static func forDuration(seconds: Int) -> PollSchedule; var delays: [Duration] }` — starts 500 ms, ×1.5 per attempt, capped at 5 s; total ceiling = `max(60, 2 × durationSeconds)` seconds, capped at 30 min.
  - New `SpoolError` case: `transcodeTimeout(title: String, seconds: Int)` with description `"Yoto is still transcoding <title> after <seconds>s."`

- [ ] **Step 0: Confirm the `POST /content` response shape** on https://yoto.dev/api/content/createOrUpdateContent and write `content_created.json` from it. If `cardId` lives elsewhere than `card.cardId`, use that path.
- [ ] **Step 1: Write failing tests**
  - Each call: exact method, path, query, `Authorization: Bearer t` (except PUT), decoded result from fixture.
  - `putHasNoAuthHeader`.
  - `pollsUntilSha`: pending, pending, done → returns track; `sleep` called twice.
  - `pollTimesOut`: always pending with a 3-step schedule → `.transcodeTimeout(title:"Song", seconds:…)`.
  - `PollScheduleTests`: first delay 500 ms; no delay > 5 s; sum ≥ 60 s for a 10 s clip; sum ≈ 2× for a 20-min clip; never > 30 min.
  - `http500MapsToError`: → `.http(status: 500, body: …)`.
- [ ] **Step 2: Run** `swift test --filter "YotoClientTests|PollScheduleTests"` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: Yoto API client`

### Task 8: YouTube media driver and doctor checks

**Files:**
- Create: `Sources/SpoolKit/Media/VideoInfo.swift`, `Sources/SpoolKit/Media/YouTubeDownloader.swift`, `Sources/SpoolKit/Media/Doctor.swift`
- Test: `Tests/SpoolKitTests/Media/YouTubeDownloaderTests.swift`, `Tests/SpoolKitTests/Media/DoctorTests.swift`, fixtures `ytdlp_info.json`, `ytdlp_private_stderr.txt`

**Interfaces:**
- Consumes: `ProcessRunner`.
- Produces:
  - `struct VideoInfo: Sendable, Equatable { var url: String; var id: String; var title: String; var durationSeconds: Int; var thumbnailURL: URL? }`
  - `struct YouTubeDownloader: Sendable { init(runner: ProcessRunner) }`
    - `func info(for url: String) async throws -> VideoInfo` — `yt-dlp --dump-single-json --no-playlist --no-warnings <url>`.
    - `func downloadAudio(_ info: VideoInfo, to dir: URL) async throws -> URL` — `yt-dlp --no-playlist -f bestaudio -x --audio-format m4a -o <dir>/%(id)s.%(ext)s <url>`; returns `<dir>/<id>.m4a`. Content type for upload: `audio/mp4`.
    - `func thumbnail(_ info: VideoInfo, http: HTTPClient) async throws -> (Data, String)?` — GET `thumbnailURL`, returns body and response `Content-Type` (default `image/jpeg`); nil when no thumbnail.
    - Non-zero exit → `SpoolError.videoUnavailable(url: String, reason: String)` with reason = last non-empty `ERROR:` line of stderr.
  - `enum DurationCap { static let defaultMinutes = 90 }`; `SpoolError.overDurationCap(url: String, minutes: Int)`.
  - `struct DoctorReport: Sendable { var ytDlpVersion: String?; var ffmpegPresent: Bool; var ytDlpOutdated: Bool; var clientIDPresent: Bool; var signedIn: Bool }`
  - `enum Doctor { static func check(runner: ProcessRunner, now: Date, clientIDPresent: Bool, signedIn: Bool) async -> DoctorReport }` — `yt-dlp --version` returns `YYYY.MM.DD`; outdated when older than 60 days. `ffmpeg -version` exit 0 → present. Update hint string: `brew upgrade yt-dlp`.

- [ ] **Step 1: Write failing tests**
  - `parsesInfoFixture`: id, title, duration (Int from Double), thumbnail.
  - `privateVideoMapsToUnavailable`: exit 1 + stderr fixture → `.videoUnavailable(url:, reason: "ERROR: [youtube] abc: Private video…")`.
  - `downloadArgsExact`: `FakeProcessRunner.calls.last?.arguments` equals the exact list above.
  - `missingYtDlp`: runner throws `.toolMissing("yt-dlp")` → propagates.
  - Doctor: `"2026.10.01"` at now 2026-11-27 → not outdated; `"2026.08.01"` → outdated; ffmpeg missing → `ffmpegPresent == false`; unparsable version → outdated true.
- [ ] **Step 2: Run** `swift test --filter "YouTubeDownloaderTests|DoctorTests"` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: yt-dlp driver and doctor checks`

### Task 9: AddPipeline

**Files:**
- Create: `Sources/SpoolKit/Pipeline/PipelineEvent.swift`, `Sources/SpoolKit/Pipeline/AddPipeline.swift`
- Test: `Tests/SpoolKitTests/Pipeline/AddPipelineTests.swift`

**Interfaces:**
- Consumes: `YouTubeDownloader`, `YotoClient`, `ContentBuilder`, `PollSchedule`, `SpoolPaths.temp`, `HTTPClient` (thumbnail).
- Produces:
  - `struct AddOptions: Sendable { var urls: [String]; var title: String; var dryRun: Bool; var maxMinutes: Int = DurationCap.defaultMinutes }`
  - `enum PipelineEvent: Sendable, Equatable { case resolving(url: String); case resolved(VideoInfo); case downloading(title: String); case uploading(title: String); case transcoding(title: String); case uploadingCover; case creating(title: String); case dryRunPlan(title: String, videos: [VideoInfo]); case created(cardId: String); case failed(String) }`
  - `struct AddPipeline: Sendable { init(downloader:, yoto:, http:, tempRoot: URL) ; func run(_ options: AddOptions) -> AsyncThrowingStream<PipelineEvent, Error> }`
  - Order: dedupe URLs keeping first occurrence → resolve **all** infos first and check every duration against the cap (fail before any download/upload) → if `dryRun`, emit `dryRunPlan` and finish → per video sequentially: download, request URL, PUT, wait transcode → cover from first video's thumbnail (cover failure is non-fatal: emit nothing, create without cover) → `createContent` → `created`. Temp dir `tempRoot/<UUID>` removed on every exit path (success, throw, cancellation).
  - Throws `SpoolError.emptyTitle` when title is blank, `SpoolError.noURLs` when `urls` empty.

- [ ] **Step 1: Write failing tests** (fakes for runner and HTTP; temp dir under `FileManager.default.temporaryDirectory`)
  - `happyPathTwoVideos`: events in exact order; `createContent` body has 2 chapters; returns `created(cardId:)`.
  - `duplicateURLsDeduped`: same URL twice → one chapter.
  - `secondVideoUnavailableCreatesNothing`: resolve fails on URL 2 → throws `.videoUnavailable`; zero `/media` or `/content` requests; temp dir gone.
  - `overCapFailsBeforeUpload`: 120-min video, cap 90 → `.overDurationCap`; zero HTTP requests to Yoto.
  - `transcodeTimeoutCreatesNothing`: no POST `/content`; temp dir gone.
  - `dryRunMakesNoYotoCalls`: emits `dryRunPlan` with both videos; zero Yoto requests; zero downloads.
  - `coverFailureIsNonFatal`: cover 500 → playlist still created without `cover`.
  - `blankTitleRejected`, `noURLsRejected`.
- [ ] **Step 2: Run** `swift test --filter AddPipelineTests` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: add pipeline`

### Task 10: CLI commands

**Files:**
- Create: `Sources/spool/Commands/Auth.swift` (`Login`, `Status`, `Logout`), `Sources/spool/Commands/List.swift`, `Sources/spool/Commands/Add.swift`, `Sources/spool/Commands/Doctor.swift`, `Sources/spool/Environment.swift`, `Sources/spool/EventPrinter.swift`
- Modify: `Sources/spool/Spool.swift` (register subcommands)
- Create: `Sources/SpoolKit/Auth/LoginFlow.swift`
- Test: `Tests/SpoolKitTests/Auth/LoginFlowTests.swift`, `Tests/SpoolTests/ParsingTests.swift` (new test target `SpoolTests` depending on `spool` — if SwiftPM won't test an executable target here, move command structs into a `SpoolCLI` library target that `spool`'s `main` calls)

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `struct LoginFlow: Sendable { init(config: AuthConfig, receiver: LoopbackReceiver, tokens: TokenManager, openURL: @Sendable (URL) throws -> Void) ; func run() async throws -> TokenSet }` — generate PKCE + state, open browser (live: `/usr/bin/open`), wait for code, exchange.
  - `Environment.live() throws -> (paths, http, runner, clientID?, tokenManager?)` composing `SpoolPaths.live`, `FallbackTokenStore(primary: KeychainTokenStore(), fallback: FileTokenStore(url: paths.tokens))`.
  - Commands:
    - `spool auth login [--client-id <id>]` — resolves client ID; if missing and no flag, prompts `Yoto client ID: ` on stdin and saves via `ClientIDResolver.save`. Prints `Signed in. Token valid until <date>.`
    - `spool auth status` — `Signed in (token valid until …)` / `Not signed in.` / missing client ID message; exit 0 / 1.
    - `spool auth logout` — deletes tokens; prints `Signed out.`
    - `spool ls` — one line per card: `<cardId>  <title>`; `No playlists yet.` when empty.
    - `spool add <url...> --new <title> [--dry-run] [--max-minutes <n>]` — `--new` required in phase 1; `--to` is not defined. Prints events one per line; final line `Created "<title>" (<cardId>). Link it to a card in the Yoto app.`
    - `spool doctor` — ✓/✗ lines for yt-dlp (+ version, "outdated: run brew upgrade yt-dlp"), ffmpeg, client ID, sign-in; exit 1 if any ✗.
  - Errors print `SpoolError.description` to stderr, exit 1; never print tokens or the client ID.

- [ ] **Step 1: Write failing tests**
  - `LoginFlowTests`: fake `openURL` captures the URL, then issues the callback request to the receiver with the captured `state`; exchange hits fake HTTP; returns tokens; store holds them. Denied callback → `.authDenied`, store empty.
  - Parsing: `add a b --new "Bedtime"` → urls `[a,b]`, title; `add a` (no `--new`) → parse error; `add --new X` (no urls) → parse error; `--max-minutes 0` → validation error; `auth login --client-id x` parses.
- [ ] **Step 2: Run** `swift test --filter "LoginFlowTests|ParsingTests"` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `swift test` (whole suite) → PASS; `swift run spool doctor` prints the report (expected ✗ for yt-dlp/ffmpeg until installed).
- [ ] **Step 5: Coverage check:** `swift test --enable-code-coverage` then `xcrun llvm-cov report .build/debug/spoolPackageTests.xctest/Contents/MacOS/spoolPackageTests -instr-profile .build/debug/codecov/default.profdata --ignore-filename-regex='Tests|\.build|Sources/spool/'` → SpoolKit line coverage ≥ 70%. If below, add tests for the uncovered SpoolKit files before committing.
- [ ] **Step 6: Commit** `feat: spool CLI commands`

### Task 11: Live end-to-end test with cleanup

**Files:**
- Create: `Tests/SpoolLiveTests/LiveAddTests.swift`, `README.md` (replace stub: install `brew install yt-dlp ffmpeg`, `spool auth login`, `spool add`, running tests and the live test)

**Interfaces:**
- Consumes: `Environment.live()`, `AddPipeline`, `YotoClient.deleteContent`, `YotoClient.listMine`.

- [ ] **Step 1: Write the test** `@Test(.enabled(if: ProcessInfo.processInfo.environment["YOTO_LIVE"] == "1")) func addCreatesPlayableCardThenDeletesIt()`:
  - Title `"[spool test] " + ISO8601 timestamp`; URL from env `SPOOL_LIVE_VIDEO` (a short, child-appropriate clip the author picks), test fails with a clear message if unset.
  - Runs the pipeline, captures `cardId`, asserts `listMine()` contains it with that title.
  - Cleanup in a `defer`-style block that runs on failure too: `deleteContent(cardId:)` only for the cardId this run produced; then asserts `listMine()` no longer contains it.
  - Never calls delete when no cardId was produced.
- [ ] **Step 2: Run** `swift test --filter SpoolLiveTests` without `YOTO_LIVE` → test reported as skipped.
- [ ] **Step 3: Author runs** (requires `brew install yt-dlp ffmpeg`, `spool auth login` done once): `YOTO_LIVE=1 SPOOL_LIVE_VIDEO=<url> swift test --filter SpoolLiveTests` → PASS, and the playlist is absent from the Yoto app afterwards. Record any API surprises (response shapes, limits) back into the spec's open questions.
- [ ] **Step 4: Commit** `test: opt-in live end-to-end test with cleanup; README`

---

## As built (2026-12-01)

All 11 tasks complete and reviewed (per-task review, then one whole-branch review and fix wave). Final tree: 125 SpoolKit tests + 19 CLI tests pass; SpoolKit line coverage ≈85% (target 70%). Task 11 Step 3 (the live run) is the author's and not yet done:

```sh
brew install yt-dlp ffmpeg
swift run spool doctor
swift run spool auth login
swift run spool add <short url> --new "Test" --dry-run
YOTO_LIVE=1 SPOOL_LIVE_VIDEO=<short, child-appropriate url> swift test --filter SpoolLiveTests
```

Deviations from this plan and the builder's rulings are recorded in the spec under **Decisions made during the build**. Main ones against the plan text: the live/CLI test targets arrived in the tasks that used them; `PipelineEvent.failed` was dropped; `LiveEnvironment` (not `Environment.live()`) lives in SpoolKit; commands live in a `SpoolCLI` library; `deleteContent` is internal and reached via `@testable`.
