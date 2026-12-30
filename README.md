# Skin Sketch

Scan part of a client's body with an iPhone or iPad Pro, then design the tattoo later on a flat,
true-size picture of their skin and see it wrapped around the 3D model.

1. **Scan**: Apple's Object Capture (camera and LiDAR) photographs the body part and builds a textured model on the device.
   The app recognises the body part from the photos and says which views are still missing.
2. **Pick the spot**: tap the middle of the tattoo spot on the 3D scan. Only the skin around it is flattened, on any body
   part, and the rest of the room is ignored. **Wrap around** unrolls a whole arm or leg for sleeves.
3. **Design**: draw with Apple Pencil or a finger, or import artwork and place it: Procreate, Photoshop,
   Illustrator, PDF, SVG or any normal picture. Sizes are real millimetres. **On body** shows the design on the skin,
   close up or on the full scan.
4. **Export**: true-size stencil PDF (normal or mirrored) or a transparent 300 dpi PNG.

Scans stay on the device. There is no server.

## Layout

- `LimbKit/`: turns a scanned mesh into a flat canvas. Plain Swift, no Apple frameworks, tested on Linux.
- `App/`: the SwiftUI app. `AppTests/`: opens one file of every artwork format. `AppUITests/`: walks the sample forearm through the whole flow.
- `project.yml`: [XcodeGen](https://github.com/yonaskolb/XcodeGen) definition; the `.xcodeproj` is generated, not committed.

Run the geometry tests without a Mac:

    docker run --rm -v "$PWD/LimbKit:/src" -w /src swift:6.4 swift test --scratch-path /tmp/build

## Builds

Day to day, build on Linux with [xtool](https://github.com/xtool-org/xtool) (needs Docker):

    dev/ios sdk ~/Downloads/Xcode_27.3.xip   # once; download it from Apple
    dev/ios login                            # once; choose API Key
    dev/ios build                            # compile only
    dev/ios run                              # compile, install and open on an iPhone over USB

Apple's licence allows its SDK only on Apple computers, so published builds always come from CI.

`CI` runs the geometry tests and compiles the app for iPhone on every pull request. It never publishes.

`Simulator` walks the sample forearm through the app and uploads screenshots. It is slow, so it only runs
when started from the Actions tab or when a pull request gets the `simulator` label. Run it before a
release or after changing screens. The simulator cannot scan.

`TestFlight` is started by hand from the Actions tab, and only from `master`. It needs a paid Apple Developer account and:

1. An app record in App Store Connect with the bundle ID from `project.yml` (`com.dashfeed.skinsketch`; change it there if taken).
2. An App Store Connect API key with the Admin role.
3. A GitHub environment named `TestFlight` with the secrets `ASC_KEY_P8` (contents of the `.p8` file), `ASC_KEY_ID`, `ASC_ISSUER_ID` and `APPLE_TEAM_ID`.

## Limits of the flat view

Skin does not flatten perfectly. Sizes are exact at the tapped spot and along every line out of it, and drift
towards the edge where the body curves both ways, as on a shoulder. The app shows by how much.

With **Wrap around**, lengths are exact along the centre line and around every ring; slanted shapes far from the
centre line get skewed where the limb tapers. Centre the tattoo and check the 3D view.
