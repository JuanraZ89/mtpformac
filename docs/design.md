# Design

Airlock is the door between two ships: gunmetal, amber beacons outside, cold light inside. It should look machined.

- **Shape.** `Plate`, a rectangle with its corners cut. No rounded rectangles.
- **Letters.** `display()`, condensed and bold, for titles and figures; `stencil()`, small monospaced capitals, for labels; the system font for everything else.
- **Colour.** All in `Theme`. Amber is this side and what is on; blue is what comes from the other. Red, yellow and green are only for how things are going, and never alone: there is always an icon or a word.
- **Gauges** are made of cells (`ProgressLine`, `Ring`), and `Hazard` stripes mark edges: use them little.
- **`Hatch`** says how the connection is: shut while waiting, turning while docking, red when something else has the device.
- **`Motion`** redraws what moves. It stops when the window is covered and for people who asked for less motion.
- **Words** are short. No paragraph under a heading to explain it.

Dark is the default. Everything has to work in light too, with text at 4.5:1 or more.

## Looking at it

`scripts/snapshots.sh` draws screens into PNG files without opening a window:

```bash
swift build
scripts/snapshots.sh Airlock OUT files copy settings
SNAPSHOT_FLAGS="--light --language es --size 1240x820" scripts/snapshots.sh Airlock OUT files
```

Scenes: `empty`, `blocked`, `docking`, `files`, `grid`, `camera`, `mac`, `search`, `settings`, `update`, `copy`, `copying`, `delete`, `rename`, `sync`. They are in `main.swift`. `mac` shows your own folders: do not publish it.

The icon is drawn with the app's own `Hatch`: `scripts/icon.sh` makes it again.
