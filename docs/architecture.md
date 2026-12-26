# Architecture

```
MTP for Mac (app)      MTPforMacCLI (terminal)
   │  └── MTPforMacUI ──┐        │
   │                  Lingo    │
   └───────── MTPKit ──────────┘
                 │
             USBBridge
```

| Module | What it is |
| --- | --- |
| `USBBridge` | Objective-C over IOUSBHost: finds MTP interfaces, opens them, moves buffers. Knows nothing about MTP. |
| `MTPKit` | The protocol, and the logic of a copy. No interface code. See [mtp.md](mtp.md). |
| `MTPforMacUI` | Colours, controls, tables, charts, and the pictures for checking the design. See [design.md](design.md). |
| `Lingo` | Translations. See [translations.md](translations.md). |
| `MTP for Mac` | The app. |
| `MTPforMacCLI` | The same engine from the terminal. |

## The app

- `AppModel` holds the state: the connection, the folder on screen, the selection, places and synced folders. Everything on the main actor.
- `OverviewPage` is the first thing after connecting. The latest photos are read from there, and only while it is on screen, because a camera folder can take long.
- `Presence`, in `MTPKit`, decides when to connect, wait, try again or let go. It only thinks, and `PresenceTests` goes through every case. `AppModel` asks it when USB changes, every two seconds while nothing is connected, and when somebody comes back to the window.
- `TransferQueue` copies one thing after another, because MTP does one thing at a time. A cable that comes loose pauses the queue; paths are kept instead of handles, which change when the device comes back.
- `MacBrowser` is the Mac's side of the window, and `PromiseKeeper` the files dragged out of it: the Finder says where they land and they are copied then.
- `DemoContent` makes the phone of **Help › Try it without a device**, in a temporary folder.
- `Updater` is Sparkle with our own dialog, `UpdateSheet`. Each version interrupts once and then waits in the sidebar. Without `SUFeedURL` in Info.plist, as in builds made by hand, it does nothing.

Views only read the model and call its methods.

## What a copy does

1. `TransferPlan` lists each destination folder once and compares names, sizes and dates. Nothing has moved yet.
2. If something is in the way, the app asks once for the whole copy, or follows the setting.
3. The plan runs. A file that fails does not stop the rest; `failures` says which and why.
4. Uploads that replace a file arrive under a temporary name and take its place at the end. On devices that cannot rename, the old file has to go first. Downloads grow under a temporary name, and the next try goes on from there.

## Tests

| Command | What |
| --- | --- |
| `swift test --filter MTPKitTests` | The protocol and the copies, against `SimulatedDevice` |
| `swift test --filter LingoTests` | Translations |
