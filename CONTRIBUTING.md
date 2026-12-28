# Contributing

Thank you for helping. Bug reports from other Macs are especially useful, because this has only been tested on one.

- **Something went wrong, or you have an idea?** [Open an issue](https://github.com/HiteshGarg098/WhoBrokeMyMac/issues/new/choose). Issues are public, so check pictures for private names.
- **A security or privacy problem?** Follow [SECURITY.md](SECURITY.md) instead.
- **A process it doesn't know?** Add a line to `tools` in [`Guide.swift`](Sources/WhoBrokeMyMacCore/Guide.swift). Test the "if stopped" text by really stopping that process.
- **A bigger change?** Open an issue first, so nobody's work is wasted.

Before opening a pull request, run `swift test` and `scripts/build-app.sh`. If you changed anything on screen, also run the window tests in [Development](docs/DEVELOPMENT.md).

Please keep to what the app promises: no network requests, nothing about usage saved, no admin access and no third-party libraries.

By contributing, you agree to share your work under the project's [GPL-3.0 licence](LICENSE).
