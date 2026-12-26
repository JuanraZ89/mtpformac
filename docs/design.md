# Design

A night sky, and the device in it, plugged into a cable of light. The strands leave its port tied together and open like an aurora; what is copied runs along them, and flies faster the faster it goes. It is the sibling of [Magnetar](https://github.com/ounce-jailbreak/magnetar), and shares its colours, letters and controls.

- **Shape.** Continuous rounded corners, thin edges lit from above, light around what is active.
- **Letters.** `display()`, wide and semibold, for titles and figures; the system font for everything else. Figures that change use monospaced digits.
- **Colour.** All in `Theme`. Two of them have a meaning everywhere: blue comes to the Mac, pink goes to the device. Red, yellow and green are only for how things are going, and never alone: there is always an icon or a word.
- **`DeviceScene`** says how the connection is: an outline over a loose plug while there is nothing, the device with its screen off while it answers, red light when something else has it, and awake when it is connected. It takes the shape of what is plugged in: a phone, a console or a camera.
- **Night.** `DeviceScene`, `LightCable` and `NightSky` stay dark in the light theme too. The cable never runs behind something to read: give it a `floor` and a `wall`.
- **`Motion`** redraws what moves. It stops when the window is covered and for people who asked for less motion.
- **Words** are short. No paragraph under a heading to explain it.

Dark is the default. Everything has to work in light too, with text at 4.5:1 or more, and in the smallest window, 900 × 560.

## Looking at it

`scripts/snapshots.sh` draws screens into PNG files without opening a window, with a made-up phone:

```bash
swift build
scripts/snapshots.sh MTPforMac OUT overview files copy
SNAPSHOT_FLAGS="--light --language es --size 1240x820" scripts/snapshots.sh MTPforMac OUT overview
```

Scenes: `empty`, `released`, `blocked`, `docking`, `overview`, `home` (the overview while something is copied), `claude`, `files`, `grid`, `camera`, `mac`, `search`, `settings`, `update`, `copy`, `copying`, `delete`, `rename`, `sync`. They are in `main.swift`. `mac` shows your own folders: do not publish it.

The icon is drawn with the app's own `DeviceScene`: `scripts/icon.sh` makes it again.
