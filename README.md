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

1. At https://dashboard.yoto.dev register a public (PKCE) client with redirect URI `http://127.0.0.1:8787/callback` and scopes `user:content:view user:content:manage family:library:view offline_access`. If you add scopes later, run `spool auth login` again: tokens only carry the scopes they were issued with.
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

spool add <url...> --to "JoJo ThanksGiving"            # add to the end of an existing playlist
spool add <url...> --to <cardId>                       # same, by card ID (if two playlists share a title)
spool add <url...> --to "JoJo ThanksGiving" --dry-run  # show what's on it and what would be added

spool doctor              # check yt-dlp, ffmpeg, config and sign-in
```

Linking the new playlist to a physical card is done in the Yoto app. Adding with `--to` keeps the same card ID, so a linked card picks up the new tracks.

`--to` skips videos whose title is already on the playlist. Before each update spool saves a copy of the playlist to `~/Library/Application Support/spool/backups/`, and afterwards it reads the playlist back to check nothing was lost.

## Tests

```sh
swift test
```

The live end-to-end tests are opt-in. They create a `[spool test] ...` playlist on your account, add a second clip to it with `--to`, check it, then delete it:

```sh
YOTO_LIVE=1 SPOOL_LIVE_VIDEO=<url> SPOOL_LIVE_VIDEO_2=<url> swift test --filter SpoolLiveTests
```

Requires `spool auth login` to have been done once.
