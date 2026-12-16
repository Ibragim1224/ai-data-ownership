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

CI runs the same two commands on every push and pull request
(see `.github/workflows/ci.yml`).

## License
MIT
