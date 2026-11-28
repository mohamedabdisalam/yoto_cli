# spool

A personal command-line tool that turns YouTube videos into playlists on your own Yoto account. It is not affiliated with or endorsed by Yoto.

## Install

```sh
brew install yt-dlp ffmpeg
swift build -c release
cp .build/release/spool /usr/local/bin/   # or any directory on your PATH
```

Or run without installing: `swift run spool <command>`.

## One-time setup

1. At https://dashboard.yoto.dev register a public (PKCE) client with redirect URI `http://127.0.0.1:8787/callback` and scopes `user:content:manage offline_access`.
2. Sign in once: `spool auth login`. On first run it asks for the client ID and saves it (or pass `spool auth login --client-id <your-client-id>`). `SPOOL_CLIENT_ID` overrides the saved value.

## Usage

```sh
spool auth login          # open the browser and sign in
spool auth status         # show whether you are signed in
spool auth logout         # forget stored tokens

spool ls                  # list your playlists

spool add <url...> --new "Bedtime Songs"
spool add <url...> --new "Bedtime Songs" --dry-run        # show the plan only
spool add <url...> --new "Bedtime Songs" --max-minutes 30 # allow videos up to 30 minutes each (default 90)

spool doctor              # check yt-dlp, ffmpeg, config and sign-in
```

Linking the new playlist to a physical card is done in the Yoto app.

## Tests

```sh
swift test
```

The live end-to-end test is opt-in. It creates a `[spool test] ...` playlist on your account, checks it, then deletes it:

```sh
YOTO_LIVE=1 SPOOL_LIVE_VIDEO=<url> swift test --filter SpoolLiveTests
```

Requires `spool auth login` to have been done once.
