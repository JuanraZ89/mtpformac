<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>
<h1 align="center">Airlock</h1>
<p align="center">Files between your Mac and your phone, camera or console, over USB.</p>

![Airlock showing the files of a phone](docs/images/files.png)

macOS cannot open an Android phone or a console that speaks MTP. Airlock can, with its own MTP implementation written from scratch in Swift: no libmtp, no Electron, 6 MB.

## What it does

- **Copies both ways**, whole folders included, with several USB requests in flight so the cable never waits for the disk.
- **Survives the cable.** A download that was cut short goes on where it stopped. An upload keeps the old file until the new one is complete, on every device that can rename files.
- **Works out the copy first.** What is already there and has not changed is left alone, and you decide once what to do with the rest: replace, keep both, or skip.
- **Copies the contents of a ZIP** without unpacking it first, which is much faster for thousands of small files.
- **Keeps folders in sync**, from the device to the Mac or the other way round. It never deletes anything.
- **Shows thumbnails**, opens files with Quick Look, and searches the whole device.
- **Takes the device back from macOS**, whose own camera importer grabs phones as soon as they are plugged in.
- **Can check every copy**, reading it back from the device.

Dark and light, English and Spanish. It tells you when there is a new version, and can install them by itself.

![A copy in progress](docs/images/copy.png)

## Install

You need macOS 15 or later on Apple silicon.

1. Download the zip from the [latest release](https://github.com/ounce-jailbreak/airlock/releases/latest), open it, and move Airlock to Applications.
2. Open it. The app is not notarized by Apple, so macOS will refuse the first time: go to **System Settings › Privacy & Security** and choose **Open Anyway**.

That is only once. The app tells you when there is a new version, shows what is new, and installs it with one click, after checking it against the key inside the app. Turn on “Update by itself”, there or in Settings, and it will not ask again.

## Connect something

| Device | What to do |
| --- | --- |
| Android | Unlock it, tap the USB notification, and choose “File transfer”. |
| Switch | Open a homebrew MTP server on the console. |
| Camera | Turn it on, in MTP or PTP mode. |

If nothing shows up, try another cable: many only charge. Nothing at hand? **Help › Try it without a device** opens a made-up phone.

> [!NOTE]
> The protocol is tested against a simulated device that speaks real MTP, packet by packet. Real devices each have their own quirks, and few have been tried yet. If yours misbehaves, please [open an issue](https://github.com/ounce-jailbreak/airlock/issues) with its model.

## From the terminal

```bash
swift run -c release AirlockCLI devices
swift run -c release AirlockCLI put ~/Music/Album /Music
swift run -c release AirlockCLI get /DCIM/Camera ~/Pictures
```

`swift run AirlockCLI` lists every command.

## Build it

```bash
git clone https://github.com/ounce-jailbreak/airlock && cd airlock
scripts/bundle.sh
open build/Airlock.app
```

You need Xcode 16 or later. More in [docs](docs/architecture.md) and [CONTRIBUTING.md](CONTRIBUTING.md).

## Privacy

Airlock connects to one place: this repository on GitHub, to look for new versions. No accounts, no analytics.

## Licence

[MIT](LICENSE). It uses [Sparkle](https://sparkle-project.org) for updates.
