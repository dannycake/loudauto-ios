<p align="center"><img src="docs/logo.png" width="128" alt="LOUDAUTO's logo: a green skunk in headphones"></p>

# LOUDAUTO for iPhone

[LOUDAUTO](https://github.com/dannycake/loudauto), the small, fast Spotify player, on your iPhone.
The app is SwiftUI. Playback is Spotify's own, through
[Spotify Soloist](https://developer.spotify.com/documentation/soloist) running inside the app.
LOUDAUTO's Rust engine runs in the app too, in-process: the same engine, library and pages as on
the desktop. It comes from `loudauto`, which this repository uses as a git submodule.

<p align="center">
  <img src="docs/screenshot-now-playing.png" width="300" alt="Now Playing: the cover, the song, the heart, the transport, a FLAC 44.1 kHz badge and the queue">
  &nbsp;
  <img src="docs/screenshot-search.png" width="300" alt="Search: tracks with covers and hearts as you type">
</p>

It's for your own phone. You build it on your own Mac with Xcode and install it yourself; there's
no App Store version.

> [!WARNING]
> **Soloist is not in this repository.** Spotify asks developers not to redistribute Soloist's
> archives or binaries. The build downloads it **straight from Spotify** onto your Mac, from
> Spotify's own download server, and it only ever goes into the build on your Mac and the app on
> your phone. [`tools/soloist-ios`](tools/soloist-ios) turns Spotify's macOS build into a library
> the iPhone app can load.

## What you need

- A Mac with Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Rust (rustup), that
  you can reach over `ssh` from the machine you build from.
- An iPhone on iOS 26 or later.
- Spotify Premium, and your own Soloist API key (Spotify only issues them to Premium accounts;
  the [loudauto README](https://github.com/dannycake/loudauto#2-get-your-soloist-api-key) says
  how to make one).
- An Apple developer account, to sign the app for your phone.

## Setup

```sh
git clone --recursive https://github.com/dannycake/loudauto-ios.git
cd loudauto-ios
```

Then write `scripts/local.env` (never committed):

```sh
LOUDAUTO_TEAM=...             # your Apple signing team id
LOUDAUTO_DEVICE=...           # your iPhone's id (xcrun devicectl list devices)
LOUDAUTO_SIM=...              # a simulator's id, for the tests (xcrun simctl list devices)
LOUDAUTO_SOLOIST_OP_REF=...   # the 1Password reference (op://vault/item/field) of your Soloist key
LOUDAUTO_MAC_HOST=macbook     # the Mac's ssh host (default macbook)
LOUDAUTO_MAC_DIR=loudauto-ios # the folder in the Mac's home to build in (default loudauto-ios)
```

The key is read with `op read` at each build and goes only to the Mac's build folders and the
app. Without `LOUDAUTO_SOLOIST_OP_REF`, the build reuses the key the Mac has from the previous
one; or put the key in `~/<LOUDAUTO_MAC_DIR>/out-ios/soloist-key` on the Mac yourself.

## Build and install

```sh
scripts/mac.sh run device   # build on the Mac, install on your iPhone and launch it
scripts/mac.sh run sim      # the same, on the simulator
scripts/mac.sh test sim     # the tests, on the simulator
```

`scripts/mac.sh` copies this checkout (the submodule included) to the Mac over `ssh`, downloads
Soloist from Spotify there, builds the engine and the app, and installs it. Signing for the
iPhone needs the Mac's login keychain unlocked: log in on the Mac, or set `LOUDAUTO_MAC_RUN` to a
helper of yours that unlocks it before running the command.

## First run

Tap **Log in** and approve the code, as on the desktop. The first time, pair Soloist: open a
Spotify app and pick **LOUDAUTO iPhone** in its device list.

> [!WARNING]
> **Rebuild before the 90 days run out.** Spotify's Soloist builds stop working 90 days after
> Spotify builds them. On the desktop, LOUDAUTO downloads a new one itself; on an iPhone it can't
> (iOS only runs signed code), so the fix is a rebuild. The app warns you 14 days ahead. Then run:
>
> ```sh
> scripts/refresh.sh            # rebuild and reinstall if Spotify has a newer Soloist
> scripts/refresh.sh --force    # rebuild and reinstall regardless
> ```
>
> If Spotify has nothing newer, it says so and when the current build expires.

## How it works

```text
 SwiftUI screens ─ EngineLink ─ engine (Rust, in-process) ─┬─ Soloist (in-process, from Spotify) ─ audio
                  Unix socket   crates/loudauto-ios         │   local WebSocket API
                                                            └─ librespot + Spotify's web API
                                                               (your library and pages, never audio)
```

- **The engine is LOUDAUTO's own,** from the `loudauto` submodule, built as a static library
  ([`crates/loudauto-ios`](crates/loudauto-ios)) with its `embedded` feature: it attaches to the
  Soloist the app hosts instead of running one as a child process.
- **The app talks to it as the desktop window does,** over the same protocol on a Unix socket.
  The tests check the app's side against the engine's own JSON (`loudauto/crates/engine-ipc/fixtures`).
- **Audio never passes through LOUDAUTO.** Soloist decrypts and plays it.
- [`vendor/`](vendor) has two small patches the iPhone build needs (sysinfo, librespot-core);
  [`vendor/VENDORED.md`](vendor/VENDORED.md) says why.

## Limits

The app has to keep running to play. When it's paused in the background, iOS suspends it, and
your other devices can't start playback on it until you open it again.

## Not affiliated with Spotify

> [!NOTE]
> This is an unofficial, personal project, not made, endorsed or supported by Spotify. Spotify
> and Soloist are Spotify AB's. It's outside what Spotify supports: Spotify's terms forbid
> modifying their software, and the iPhone build has to adapt Soloist to run at all. Use it at
> your own risk.

## License

The code here is [MIT](LICENSE). Soloist is not part of it; its third-party notices come with the
download (`THIRD_PARTY_LICENSES.txt`).
