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

        let fs = manifest.frameSize
        var frames: [CGImage] = []
        for i in 0..<(cg.width / fs) {
            if let f = cg.cropping(to: CGRect(x: i * fs, y: 0, width: fs, height: cg.height)) {
                frames.append(f)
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
