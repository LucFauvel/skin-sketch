# Contributing to Skin Sketch

Thanks for helping out. To report a problem or suggest a feature, see [Contributing in the README](README.md#contributing).
This page is about the code.

## Find your way around

- `LimbKit/`: turns a scanned mesh into a flat canvas, guides the scan and reads Procreate files. Plain Swift, tested on Linux.
- `App/`: the SwiftUI app.
- `AppTests/`: opens artwork files in each main format.
- `AppUITests/`: walks the sample forearm through the whole flow.
- `project.yml`: the [XcodeGen](https://github.com/yonaskolb/XcodeGen) definition. The `.xcodeproj` is generated, not committed.

## Build and test

**LimbKit**, on any computer with Docker:

    docker run --rm -v "$PWD/LimbKit:/src" -w /src swift:6.4 swift test --scratch-path /tmp/build

**The app on a Mac**: run `scripts/generate-project.sh`, open `SkinSketch.xcodeproj` and choose your own signing team.

**The app on Linux**, with [xtool](https://github.com/xtool-org/xtool) in Docker:

    dev/ios sdk ~/Downloads/Xcode_27.3.xip   # once; download it from Apple
    dev/ios login                            # once; choose API Key
    dev/ios build                            # compile only
    dev/ios run                              # compile, install and open on an iPhone over USB

Apple's license allows its SDK only on Apple computers, so published builds always come from CI.

Running on your own iPhone may need a different bundle ID: change `com.dashfeed.skinsketch` in `project.yml` (Mac) or
`xtool.yml` (Linux), and leave that out of your pull request. The simulator can't scan, so use the sample forearm there.

## Pull requests

- Keep each pull request to one change, and say how you tested it. For scanning changes, name the device and body part.
- Add a test when you change `LimbKit`.
- Never commit real scans, photos of clients, or signing keys.

`CI` tests LimbKit and compiles the app on pull requests. `Simulator` runs the app tests and uploads screenshots. It is
slow, so it only runs when a maintainer adds the `simulator` label or starts it from the Actions tab.

## Releases (maintainers)

`TestFlight` is started by hand from the Actions tab, and only from `master`. To publish from your own fork you need a paid
Apple Developer account and:

1. An app record in App Store Connect with your own bundle ID, also set in `project.yml`.
2. An App Store Connect API key with the Admin role.
3. A GitHub environment named `TestFlight` with the secrets `ASC_KEY_P8` (contents of the `.p8` file), `ASC_KEY_ID`,
   `ASC_ISSUER_ID` and `APPLE_TEAM_ID`.
