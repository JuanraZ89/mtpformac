# MTP

MTP is PTP, the protocol of cameras, with more operations. The Mac asks, the device answers, one transaction at a time: a command, maybe data in one direction, and a response.

| File | What |
| --- | --- |
| `Wire.swift` | Operation codes, little-endian datasets, strings and dates |
| `BulkPipe.swift` | The two bulk pipes, as a protocol with two implementations: `USBPipe` and `SimulatedDevice` |
| `Session.swift` | Transactions. Blocking, always from one background queue |
| `Device.swift` | The public API: list, read, upload, rename, move, delete |
| `Transfer.swift` | Copies of whole folders |
| `Discovery.swift` | What is plugged in, and taking it back from macOS |

## Things worth knowing

- **Speed.** Files move in 4 MiB requests with several in flight, in buffers the USB controller uses without copying.
- **Empty packets.** Data whose length is a multiple of the packet size ends with an empty packet. Forget it and the device waits for ever.
- **More than 4 GiB.** The length does not fit in the header, which then says `0xFFFFFFFF`; the data ends with a short packet. Sizes come from the 64-bit property.
- **Listing.** With `GetObjectPropList` a folder arrives in one go. Devices without it are asked item by item.
- **Going on.** Downloads use `GetPartialObject64`, or `GetPartialObject` for the first 4 GiB, in pieces: so they can be cancelled without breaking the session.
- **Cancelling an upload** is a control request (`0x64`), and then asking for the status (`0x67`) until the device is ready again.
- **Names.** Phones and SD cards do not tell “A” from “a”. Some consoles refuse anything outside ASCII.
- **ptpcamerad.** macOS starts it when anything like a camera is plugged in, and it keeps the interface. MTP for Mac asks it to quit and takes its turn, which can be turned off in Settings.
- **Trust.** Names come from the device: a copy never writes outside the chosen folder, whatever they say.

## Without a device

`SimulatedDevice` is a folder of this Mac behind a real MTP conversation, packet boundaries included. It can have the quirks of others: split headers, only ASCII, a limited speed, or a cable that comes out after so many bytes.

```bash
"build/MTP for Mac.app/Contents/MacOS/MTPforMac" --demo FOLDER
swift run MTPforMacCLI ls / --demo FOLDER
```

If you find a device that does something else, teach it to `SimulatedDevice` first, then write the test, then the fix.
