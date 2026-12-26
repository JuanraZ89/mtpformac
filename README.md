<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>
<h1 align="center">MTP for Mac</h1>
<p align="center">Files between your Mac and your phone, camera or console, over USB.</p>
<p align="center"><a href="https://juanraz89.github.io/mtpformac/">juanraz89.github.io/mtpformac</a></p>

![MTP for Mac with a phone plugged in](docs/images/overview.png)

macOS cannot open an Android phone or a console that speaks MTP. MTP for Mac can, with its own MTP implementation written from scratch in Swift: no libmtp, no Electron, 7 MB.

## What it does

- **Copies both ways**, whole folders included, with several USB requests in flight so the cable never waits for the disk.
- **Survives the cable.** A download that was cut short goes on where it stopped. An upload keeps the old file until the new one is complete, on every device that can rename files.
- **Works out the copy first.** What is already there and has not changed is left alone, and you decide once what to do with the rest: replace, keep both, or skip.
- **Copies the contents of a ZIP** without unpacking it first, which is much faster for thousands of small files.
- **Keeps folders in sync**, from the device to the Mac or the other way round. It never deletes anything.
- **Shows the device and its latest photos** as soon as you plug it in, with thumbnails, Quick Look, and a search through all of it.
- **Finds the device by itself**, whether it was already there or you plug it in later, and tries again when it does not answer at first.
- **Takes the device back from macOS**, whose own camera importer grabs phones as soon as they are plugged in.
- **Can check every copy**, reading it back from the device.
- **Works with Claude**, if you let it: ask for your files in your own words.

Dark and light, English and Spanish. It tells you when there is a new version, and can install them by itself.

![A copy in progress](docs/images/copy.png)

![The files of a phone](docs/images/files.png)

## Compared with OpenMTP

[OpenMTP](https://github.com/ganeshrvel/openmtp) is the best known open source MTP app for the Mac. This is what MTP for Mac does differently, checked against OpenMTP 3.3.0 and its source in December 2026.

| | MTP for Mac | OpenMTP |
| --- | --- | --- |
| Built with | Swift, a native Mac app | Electron |
| Installed size | 7 MB | 351 MB |
| A copy that was cut short | Goes on where it stopped | Starts again ([#453](https://github.com/ganeshrvel/openmtp/issues/453), [#465](https://github.com/ganeshrvel/openmtp/issues/465)) |
| Files that are already there | Leaves the same ones alone; replace, keep both or skip the rest | Asks once, then replaces them all |
| macOS holding on to the phone | Takes it back by itself | Not yet ([#483](https://github.com/ganeshrvel/openmtp/issues/483)) |
| Folders in sync | Yes | Not yet ([#2](https://github.com/ganeshrvel/openmtp/issues/2)) |
| Thumbnails | Yes | Not yet ([#144](https://github.com/ganeshrvel/openmtp/issues/144)) |
| Contents of a ZIP, straight to the device | Yes | No |
| Reading each copy back to check it | Optional | No |
| Search in the whole device | Yes | No |
| Languages | English and Spanish | English |

Where OpenMTP is ahead: years of use with a great many devices, Intel Macs and older versions of macOS, and Apple's notarization. Speed is not in the table because it has not been measured on the same device yet.

## Install

You need macOS 15 or later on Apple silicon.

1. Download the zip from the [latest release](https://github.com/JuanraZ89/mtpformac/releases/latest), open it, and move MTP for Mac to Applications.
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
> The protocol is tested against a simulated device that speaks real MTP, packet by packet. Real devices each have their own quirks, and so far the only one tried is a Switch 2. If yours misbehaves, please [open an issue](https://github.com/JuanraZ89/mtpformac/issues) with its model.

## With Claude

The app is also an [MCP](https://modelcontextprotocol.io) server, so Claude can list, find, read and copy the files of your device. It starts turned off.

1. In **Settings › Claude**, choose what it can do: look and copy to the Mac, or everything.
2. Press **Claude Code** or **Claude Desktop** to copy what each one needs, and paste it where the app says.

Then ask: “copy this week's photos to my Mac”, “what takes the most space on the console?”. Copies show up in the app like any other. Claude leaves files that are already there alone unless told otherwise, asks you in the app before deleting, and cannot touch hidden folders or the Library of your Mac.

## From the terminal

```bash
swift run -c release MTPforMacCLI devices
swift run -c release MTPforMacCLI put ~/Music/Album /Music
swift run -c release MTPforMacCLI get /DCIM/Camera ~/Pictures
```

`swift run MTPforMacCLI` lists every command.

## Build it

```bash
git clone https://github.com/JuanraZ89/mtpformac && cd mtpformac
scripts/bundle.sh
open "build/MTP for Mac.app"
```

You need Xcode 16 or later. More in [docs](docs/architecture.md) and [CONTRIBUTING.md](CONTRIBUTING.md).

## Privacy

MTP for Mac connects to one place: this repository on GitHub, to look for new versions. No accounts, no analytics.

## Licence

[MIT](LICENSE). It uses [Sparkle](https://sparkle-project.org) for updates.
