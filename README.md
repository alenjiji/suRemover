# suRemover
{superuser}

An app remover for macOS. So far it only finds the files that belong to an app
and shows them. It never deletes anything.

## Use

Build and open the window:

```bash
scripts/build-app.sh && open build/suRemover.app
```

Choose an app from the list, or drop one on the window or the Dock icon.

Or use the command line:

```bash
swift run suremover firefox
```

`swift run suremover --help` lists the options. An app can be given by name, path or bundle ID.

## Confidence levels

| Level | Meaning |
|---|---|
| high | Matched on a unique identifier, or on a launch item that runs the app |
| medium | Matched on something that is not unique, such as the app's name |
| low | A guess, often shared with other software. Never preselect these |

## Layout

- `Sources/RemoverCore`: all the logic, shared by the window and the command line
  - `AppIdentity.swift` reads the app: names, IDs, signature, components
  - `Locations.swift` lists where to look
  - `Matcher.swift` holds the matching rules and never touches the disk
  - `Scanner.swift` puts them together
- `Sources/suRemoverApp`: the SwiftUI window
- `Sources/suremover`: the command-line tool
- `scripts/build-app.sh`: packages the window as `build/suRemover.app`; Xcode is not needed
- `scripts/make-icon.swift`: draws `Resources/AppIcon.icns`
- `Tests`: run against fake apps in a temporary folder

## Test

```bash
swift test --disable-xctest
```

## Known limits

- Looks only at the top level of each location, plus the developer's own folder.
- Does not look at keychain items, kernel or system extensions, fonts, plug-in
  folders, or the files listed in installer receipts.
- Containers that macOS names with a random ID are not matched.
