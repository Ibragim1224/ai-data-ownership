# AI Data Ownership

Own your AI chat history. This tool processes the data exports you download yourself
from ChatGPT (and later Claude and Gemini) **entirely on your own computer**:
nothing is uploaded anywhere.

## Status
Early development. First milestone: a local parser for the official ChatGPT export
(`conversations.json`) with simple stats.

## Principles
- Local-only processing: no network calls with your data
- Works only on exports you requested and downloaded yourself
- Tests use fake sample data, never real conversations

## Development
The app logic lives in the Swift package `AIDataOwnershipCore` (Foundation only,
works on Linux and Apple platforms). You need Swift 6.0 or newer.

```sh
swift build   # compile the package
swift test    # run the tests (Swift Testing)
```

### iPhone app
The SwiftUI app lives in `App/` (needs a Mac with Xcode 16 or newer):

- `App/AIDataOwnership.xcodeproj`: the app (welcome, import guide, file picker, scan, results,
  dashboard, recap slides and a numbers-only share card).
- `App/ExportImportKit`: small package used by the app. It unzips the export on the
  device (no third-party code), runs the core scanner and builds the core
  `ScanReport`, plus the dashboard and recap data. Test it with
  `swift test --package-path App/ExportImportKit`.

The app icon is drawn by `App/Tools/make_icon.swift` (run it with `swift` to redraw it).

Open the project in Xcode and run it on an iPhone simulator. No network code,
no analytics, and nothing from your export is logged. The share card (numbers only)
leaves the phone only when you tap Share.

CI runs the same two commands on every push and pull request
(see `.github/workflows/ci.yml`). The macOS job also tests `ExportImportKit` and
builds the iPhone app.

## License
All rights reserved. The code is public for viewing only; reuse needs written permission. See [LICENSE](LICENSE).
