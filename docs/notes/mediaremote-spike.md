# Spike 3.1 — MediaRemote universal now-playing

**Verdict: GO.** Verified empirically on this machine (macOS 26 / Tahoe, 2026-06-05).

## What was tested

[`ungive/mediaremote-adapter`](https://github.com/ungive/mediaremote-adapter) — the
post-15.4 entitlement workaround: `/usr/bin/perl` (an Apple platform binary whose
bundle id `com.apple.perl` passes mediaremoted's entitlement check) dynamically
loads a small adapter framework that calls the private MediaRemote API and prints
JSON to stdout. No SIP changes, no entitlement spoofing.

The adapter framework compiles directly with clang — no cmake needed:

```bash
clang -dynamiclib -fobjc-arc -I include -I src \
  src/adapter/*.m src/private/MediaRemote.m src/utility/*.m \
  -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
  -o MediaRemoteAdapter.framework/MediaRemoteAdapter
```

## Results

| Command | Result |
|---|---|
| `test` | exit 0 — entitled and functional on macOS 26 |
| `get --no-artwork` | full JSON: title, artist, album, elapsedTime, duration, playing, bundleIdentifier, track numbers |
| `stream --no-artwork` | initial snapshot + REAL-TIME diff lines (`{"type":"data","diff":true,"payload":{"playing":true}}` arrived the instant Spotify started) |

## Why this beats the AppleScript bridge

- **Any app** — Safari/YouTube, Podcasts, IINA… not just Spotify/Music
- **Push, not poll** — `stream` mode kills the 3s ambient poll and its osascript subprocess churn entirely; track changes appear instantly
- **Artwork inline** — `artworkData` (base64) in the payload; no Spotify-CDN fetch, no Music raw-descriptor dance
- **Richer state** — elapsed/duration/playbackRate in every payload (scrubber gets live position for free)

## Integration sketch

1. Bundle `mediaremote-adapter.pl` + the compiled `MediaRemoteAdapter.framework`
   into `Perch.app/Contents/Resources/` (build step in scripts/run.sh).
2. `MediaSource` protocol; `MediaRemoteSource` spawns the perl `stream` process
   at launch, parses JSON lines off-main, publishes through the existing
   MediaBridge surface (title/artist/artwork/isPlaying/position/duration).
3. Commands (`playPause`, `next`, `seek`) via short-lived `send`/`seek`
   invocations of the same script.
4. Keep `AppleScriptMediaSource` as the fallback when `test` exits non-zero
   (future macOS tightening).

## Risks

- Private API by proxy — Apple could gate the perl loophole in any release;
  the `test` command is the canary, fallback stays wired.
- License: BSD — attribution required when bundling. (BoringNotch and others
  ship this same adapter.)
