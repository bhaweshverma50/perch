import AppKit

/// Loads a pet sprite sheet (one row of square frames) + its manifest, slicing the
/// sheet into per-frame CGImages once. Returns nil when assets are missing (bare
/// `swift run` / tests have no bundle, or a bad sheet) so the app degrades gracefully
/// instead of crashing.
struct PetSprite {
    let manifest: PetManifest
    let frames: [CGImage]

    /// `Bundle.main.resourcePath + /sprites/<name>/{sheet.png,pet.json}` — the same
    /// runtime-path pattern MediaRemoteStream uses, so it works with the hand-rolled
    /// .app bundle (run.sh stages assets/sprites into Contents/Resources/sprites).
    static func load(_ name: String) -> PetSprite? {
        guard let res = Bundle.main.resourcePath else { return nil }
        let dir = res + "/sprites/" + name
        guard let jsonData = FileManager.default.contents(atPath: dir + "/pet.json"),
              let manifest = try? JSONDecoder().decode(PetManifest.self, from: jsonData),
              let image = NSImage(contentsOfFile: dir + "/sheet.png"),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              manifest.frameSize > 0
        else { return nil }

        // Slice a square-frame sheet in row-major order — works for a single row (our
        // generated pet) AND for 2-D grids (most sprite sheets found online). Frame
        // index = row*cols + col, which is what manifests reference.
        let fs = manifest.frameSize
        let cols = cg.width / fs
        let rows = max(1, cg.height / fs)
        var frames: [CGImage] = []
        for r in 0..<rows {
            for c in 0..<cols {
                if let f = cg.cropping(to: CGRect(x: c * fs, y: r * fs, width: fs, height: fs)) {
                    frames.append(f)
                }
            }
        }
        guard !frames.isEmpty else { return nil }
        return PetSprite(manifest: manifest, frames: frames)
    }

    /// Frames for a named animation, in sheet order, plus its fps. Falls back to the
    /// whole sheet at the manifest's base fps for an unknown/empty animation.
    func images(for anim: String) -> (frames: [CGImage], fps: Double) {
        guard let a = manifest.animations[anim] else { return (frames, manifest.fps) }
        let imgs = a.frames.compactMap { $0 >= 0 && $0 < frames.count ? frames[$0] : nil }
        return (imgs.isEmpty ? frames : imgs, a.fps)
    }
}
