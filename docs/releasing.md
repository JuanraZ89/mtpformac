# Releasing

Installed copies look at `releases/latest/download/appcast.xml` every six hours. They show what is new and wait for a click, or, where “Update by itself” is on, download it and put it in place when the app quits. So a release reaches everybody, and cannot be taken back: only followed by another one.

1. Raise `VERSION`, and say what is new in `CHANGELOG.md` under `## <version>`. People read it in the app.
2. Commit and push to `main`.
3. `scripts/release.sh` runs the tests, builds, signs, and leaves the files in `build/release`. Try that app.
4. `scripts/release.sh --publish` does it again and publishes the GitHub release.

The build number is the number of commits, and Sparkle only installs a higher one: never rewrite the history of `main`.

## Trying the updater

A copy with a lower build number takes the version that is published and restarts into it, without a click:

```bash
BUILD_NUMBER=0 scripts/bundle.sh --release
"build/MTP for Mac.app/Contents/MacOS/MTPforMac" --take-updates
```

Run `scripts/bundle.sh` again when you are done.

## Keys

They are in `~/.config/mtpformac-release`, made once by `scripts/setup-keys.sh`, and never in the repository.

| File | What for | If it is lost |
| --- | --- | --- |
| `sparkle_private_key` | Signs the updates. Its public half is in `Resources/sparkle_public_key.txt` and inside every copy. | Nobody can be updated again: they have to download the app by hand. |
| `certificate.p12`, `signing.keychain-db` | Signs the app. | macOS asks everybody again for access to their folders. |
| `keychain_password` | Opens the other two. | Same as losing them. |

Keep a copy of the folder somewhere safe. Whoever has it can publish updates that every copy will accept.

## Without an Apple certificate

The certificate is self-signed. It gives the app a stable identity, but Apple does not know it, so macOS asks for “Open Anyway” the first time. Signing with a Developer ID and notarizing would remove that step.
