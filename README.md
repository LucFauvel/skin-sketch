<p align="center"><img src="docs/icon.png" width="128" alt="Skin Sketch icon: a worn white blackletter S on black"></p>

<h1 align="center">Skin Sketch</h1>

<p align="center">Scan your client's skin in 3D, design the tattoo later, and see how it sits on their body before you ink it.</p>

<p align="center">
  <img src="docs/pick.png" width="240" alt="Picking the tattoo area on a 3D scan of a forearm">
  <img src="docs/design.png" width="240" alt="Drawing on the flattened skin">
  <img src="docs/on-body.png" width="240" alt="The same drawing shown on the curved skin">
</p>
<p align="center"><sub>Pick the spot, draw on the flat skin, check it on the body. Shown with the built-in sample forearm.</sub></p>

Skin Sketch is an iPhone and iPad app for tattoo artists. The client only has to sit still for the scan. After that you
have a true-size model of their skin to design on whenever you like.

- **Any body part**: arms, legs, chest, back, shoulders and more.
- **Your own tools**: draw in the app, or bring in artwork from Procreate, Photoshop or Illustrator.
- **Real sizes**: artwork is measured in millimetres on the skin, and stencils print at true size.
- **Private**: no account and no server. Scans stay on your device unless you share or back them up.

> [!NOTE]
> Skin Sketch is in early testing and is not on the App Store yet.

## What you need

- **To design**: an iPhone or iPad with iOS 17 or iPadOS 17 or later. Apple Pencil works on iPad.
- **To scan**: a model with LiDAR, meaning an iPhone 12 Pro or later Pro model, or an iPad Pro from 2021 or later.

No LiDAR? Import a 3D scan as a USDZ file, or tap **Use sample forearm** to try the app.

## How it works

### 1. Scan

Create a project, tap **Scan** and move slowly around the tattoo spot. The app recognises the body part and tells you
which angles are still missing. Building the 3D model takes a few minutes. Your client can move by then, but keep the app
open.

For a good scan:

- Settle the client so the spot stays completely still. Movement blurs the model.
- Use bright, even light.
- Start far enough back to see the body around the spot, then slowly move in.
- Go around as far as you can, then repeat from higher up and lower down.

### 2. Pick the spot

Tap the middle of the tattoo spot on the scan, then set the size of the area. Drag the blue area to move it. For a sleeve,
choose **Wrap around** to unroll the whole arm or leg.

You can move the area later with **Change area**. Your design stays in the middle of it.

### 3. Design

- **Draw** with Apple Pencil or your finger.
- **Place** artwork from Photos or Files, then drag, pinch or twist it into position. You can also mirror it, fade it, or
  remove its white background.
- **On body** shows the design on the skin. Tap **Full scan** to see it on everything you scanned.

### 4. Export

Tap **Export** in the **⋯** menu to share a stencil PDF, a mirrored stencil PDF, or a transparent 300 dpi PNG.

Print PDFs at 100%, without "fit to page", and check the 50 mm line with a ruler before you use the stencil.

## Artwork files

| Format | Good to know |
| --- | --- |
| Procreate (`.procreate`) | Hide the background layer in Procreate if you don't want it. Very large canvases are scaled down. |
| Photoshop (`.psd`, `.psb`) | |
| Illustrator (`.ai`) | Save with **Create PDF Compatible File** turned on. |
| PDF | Only the first page is used. |
| SVG | |
| PNG, JPEG, HEIC and other pictures | A transparent PNG works best. |

Each file comes in as one flat picture, without its layers. From other apps, such as Clip Studio Paint, export a PNG or PSD.

**White ink disappearing?** Turn off **Remove white background** for that artwork.

## How accurate is it?

Curved skin never flattens perfectly. Sizes are exact at the spot you tapped and drift towards the edge where the body
curves both ways, as on a shoulder. The app tells you by how much. With **Wrap around**, designs far from the centre line
can skew where the limb gets narrower.

Keep the design near the middle of the area and check it with **On body**. How good the scan is matters too, so measure
before you commit to a tight fit.

## Contributing

Tattoo artists and developers are both welcome.

- **Something wrong or missing?** [Open an issue](https://github.com/LucFauvel/skin-sketch/issues). Say which device and iOS
  version you use, which body part you scanned, and what happened. Issues are public, so don't post photos or scans of a
  client without their permission.
- **Want to change the code?** Fork the repo and open a pull request against `master`. For anything big, open an issue
  first so we can agree on the approach. [CONTRIBUTING.md](CONTRIBUTING.md) covers building and testing. You don't need a Mac.

Contributions are released under the same license as the app.

## License

[GPL-3.0](LICENSE). You can use, change and share Skin Sketch, but if you distribute a changed version you must share its
source under the same license.
