# Speak Duet screenshot studio

[Compare the three sets and download the full-size JPGs](https://speak-duet-screenshot-studio.sivan412.chatgpt.site). Postcards uses travel illustrations, Wave uses the app’s colors, and Atlas combines both. Each English (US) set has eight 1320 × 2868 images for the large iPhone display. Upload one set in numerical order.

1. Train platform in Spanish
2. Ordering ramen in Japanese
3. Directions to a café in French
4. Hotel check-in in Italian
5. Face to Face
6. Two connected iPhones
7. Resume from History
8. Offline language preparation

The screens come from the iPhone simulator with fictional conversations in the Speak Duet UI. The test setup simulated listening, language availability, subscription access and pairing. The two phones show opposite sides of one sample exchange. Verify pairing on two physical iPhones before using that promotion. Check the captures and Pro disclosures against the shipping build before upload.

The source directory includes the selected screen captures, generated travel illustrations, and fonts with their licenses. No Apple account or Firebase configuration is needed to render them.

## Regenerate on macOS

Run from this directory with the Xcode command line tools installed.

```sh
mkdir -p build/masters build/previews gallery/dist/full gallery/dist/thumb
swiftc -module-cache-path build/swiftmods source/render.swift -o build/draw
build/draw
swiftc -module-cache-path build/swiftmods source/quality.swift -o build/qa
build/qa
```

To rebuild a subset, pass set IDs or individual names, such as `build/draw wave atlas-06`. The quality check expects all three sets. It decodes the PNG masters, JPGs and thumbnails and checks dimensions, color and opacity.

The lossless masters go into `build/masters`. Full-size JPGs go into `gallery/dist/full`. Rendering also writes the gallery thumbnails and image manifest. The ChatGPT Site has its own repository in `gallery/` on the original workstation. Rebuilding the assets leaves the live site unchanged.
