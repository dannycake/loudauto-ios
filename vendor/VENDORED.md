# Vendored crates

Both are wired in by this repository's root `Cargo.toml` (`[patch.crates-io]` and
`[patch."https://github.com/librespot-org/librespot"]`). Cargo only honours `[patch]` in the
root workspace, which is why they live here and not in the `loudauto` submodule: its own
workspace builds the desktop player unpatched.

## sysinfo 0.36.1

**Why:** librespot-core (pinned at `99b6088b`) depends on `sysinfo = "0.36"`, and sysinfo 0.36.1
doesn't build for `aarch64-apple-ios`: `ProcessInner::open_files` calls `libc::proc_pidinfo`,
which the libc crate doesn't expose for iOS. librespot-core only uses `System::os_version()`.

**What changed:** only `src/unix/apple/process.rs`. On iOS, `open_files` returns `None`; on every
other target, the code is crates.io's, unchanged. `Cargo.toml` allows the `deprecated` lint:
as a path dependency, its two `fetch_update` warnings would show in every build of ours.

**How to drop it:** when the librespot pin moves to a release whose sysinfo builds for iOS (0.36.x
never got a fix; the line went on to 0.37+), delete `vendor/sysinfo` and the
`[patch.crates-io]` entry in the root `Cargo.toml`, then run
`cargo +1.99.1 build --release --target aarch64-apple-ios -p loudauto-ios` on the Mac (at this
repository's root).

## librespot-core (librespot @ 99b6088b)

**Why:** librespot-core reports the build target's OS to Spotify (`config::OS`, from
`std::env::consts::OS`) in the access-point login, the handshake, login5 and its version
strings. The iPhone app logs in with Spotify's desktop client ID (spot-core's
`desktop_config()`), and Spotify's access points refuse that ID from an iPhone platform: every
access point answers "try another access point". The app runs beside Soloist's macOS build.

**What changed:** only `src/config.rs`: on iOS, `OS` is `"macos"`; on every other target it is
`std::env::consts::OS`, as upstream. `Cargo.toml` has the fields it inherited from librespot's
workspace filled in (rust-version 1.85, MIT, the repository, edition 2024), its two sibling
crates (`librespot-oauth`, `librespot-protocol`) taken from the same git rev, and no
`[lints] workspace = true`.

**How to drop it:** when the iPhone app no longer builds librespot for iOS, or librespot lets a
caller choose the reported OS, delete `vendor/librespot-core` and the
`[patch."https://github.com/librespot-org/librespot"]` entry in the root `Cargo.toml`. Moving the
librespot pin means re-vendoring this at the new rev.
