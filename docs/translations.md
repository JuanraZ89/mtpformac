# Translations

English is the language of the code. Every sentence goes through `t()`, from the `Lingo` module:

```swift
t("Remove “\(name)”?")                                        // looked up as "Remove “%@”?"
t(count, one: "1 file", many: "\(count) files")              // things that are counted
```

The Spanish tables are dictionaries from the English sentence, one `Spanish.swift` per module. When Spanish needs another order, number the gaps: `"En %2$@: «%1$@»"`.

- A number inside `t()` is written as each language does: 12,345 or 12.345. Where that would be wrong, as in a port, pass a `String`.
- The language follows the Mac, and can be changed in Settings. Views redraw by themselves.
- `LingoTests` reads the sources and fails when a sentence is missing in Spanish, when the gaps do not match, or when the table has something nobody says.

## Another language

1. Add a case to `Language` in `Sources/Lingo/Lingo.swift`, and say in `best(_:)` who gets it.
2. Give `Lingo` a table for it, and write one per module next to `Spanish.swift`.
3. Add it to `LookSettings`, to `CFBundleLocalizations` in `Resources/MTPforMac.plist`, and an `.lproj` with `InfoPlist.strings`.
4. Extend `LingoTests` to check the new tables.
