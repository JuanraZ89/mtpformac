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
| `MCPKit` | What it takes to talk with Claude: the Model Context Protocol, the socket between two processes, and which folders of the Mac are allowed. Knows nothing about devices. |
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

## Claude

```
Claude ── stdin/stdout ── MTPforMac --mcp ── socket ── MTP for Mac ── USB
```

Only one program can have the device open, so Claude goes through the app. `AssistantRelay` is the process that Claude starts: it answers what it can by itself, and passes each tool on to the app, opening it hidden when it is closed. `Assistant` is the side of the app.

- The socket exists only while Settings allows something, in a folder that only its owner can enter. The app checks the level on every request; the relay's check is only there to explain.
- Copies go through `TransferQueue`, so they can be seen and stopped. A tool waits 20 seconds for its copy and then says how it is going; `copies` tells the rest.
- While something is being copied, only what is already known can be listed: MTP does one thing at a time.
- Names on a device are somebody else's words, and may be written to fool an assistant. That is why `MacPlace` keeps it out of hidden folders and the Library, and why a person agrees to each deletion.
- `MCPServer` speaks the versions of the protocol that start with `initialize`. Newer clients fall back to it.

## What a copy does

1. `TransferPlan` lists each destination folder once and compares names, sizes and dates. Nothing has moved yet.
2. If something is in the way, the app asks once for the whole copy, or follows the setting.
3. The plan runs. A file that fails does not stop the rest; `failures` says which and why. If the cable comes loose, `TransferMemory` keeps what was done and which files were in the way from the start, so the next try goes on with the same choice.
4. Uploads that replace a file arrive under a temporary name and take its place at the end. On devices that cannot rename, the old file has to go first. Downloads grow under a temporary name, and the next try goes on from there.

## Tests

| Command | What |
| --- | --- |
| `swift test --filter MTPKitTests` | The protocol and the copies, against `SimulatedDevice` |
| `swift test --filter MCPKitTests` | The protocol and the link with Claude, and the folders it can use |
| `swift test --filter LingoTests` | Translations |
