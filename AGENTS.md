# MTP for Mac

A native Mac app that copies files to and from phones, cameras and consoles over USB, with its own MTP implementation. Swift, SwiftUI with AppKit tables, macOS 15 or later, Apple silicon, SwiftPM without an Xcode project.

## Commands

```bash
swift build                                        # debug
swift test --filter MTPKitTests                    # protocol and copies, against a simulated device
swift test --filter MCPKitTests                    # what Claude talks to
swift test --filter LingoTests                     # nothing left without translating
scripts/snapshots.sh MTPforMac OUT overview copy    # screens as PNG, without opening a window
scripts/bundle.sh                                  # build/MTP for Mac.app
```

Run one suite at a time with `--filter`. There is no linter: match the code around.

## Where things are

- `Sources/USBBridge`: IOUSBHost, in Objective-C.
- `Sources/MTPKit`: the protocol and the logic of a copy. [docs/mtp.md](docs/mtp.md)
- `Sources/MCPKit`: the MCP server that Claude talks to. Its tools are in `Sources/MTPforMac/Assistant.swift`.
- `Sources/MTPforMacUI`: the design. [docs/design.md](docs/design.md)
- `Sources/Lingo`: translations. [docs/translations.md](docs/translations.md)
- `Sources/MTPforMac`: the app. [docs/architecture.md](docs/architecture.md)
- `Sources/MTPforMacCLI`: the terminal version.
- `docs/index.html` and `docs/site`: [the web page](https://juanraz89.github.io/mtpformac/), in English and Spanish, without a build step. A push to `main` publishes it. It finds the latest release by itself.

## Rules

- Everything in the code is in English: names, comments, logs, tests, file names. What the user reads goes through `t()` and needs its Spanish: see [docs/translations.md](docs/translations.md).
- Comments say why, in a sentence, and only when the code cannot. No banners, no commented-out code.
- No new dependency without talking about it first.
- Colours come from `Theme`, never from a literal in a view. Read [docs/design.md](docs/design.md) before touching how anything looks, and look at the result with `scripts/snapshots.sh` in dark, light and Spanish, and in a small window.
- Every icon-only button has a label. Colour is never the only sign of anything.
- The interface stays on the main actor, and slow work out of it.

## Be careful with

- **Other people's files.** An upload never removes the old file before the new one is complete (unless the device cannot rename), a sync never deletes, and names that come from a device never reach a path without being checked.
- **What Claude can do.** It starts turned off, the app checks the level on every request, and deleting asks a person. A new tool that changes the device goes in `needAll`. [docs/architecture.md](docs/architecture.md)
- **Real devices.** Do not write to one to try something: use `--demo FOLDER`, or `SimulatedDevice` in a test. A change in the protocol needs a test there.
- **The `mac` scene** of the snapshots shows the folders of whoever runs it. Do not commit it.
- **Releases** reach every installed copy by themselves. Do not run `scripts/release.sh --publish`, or rewrite the history of `main`, unless you were asked to. [docs/releasing.md](docs/releasing.md)
- **Keys** are outside the repository, in `~/.config/mtpformac-release`. Never print, copy or commit them.
