import Foundation

@main struct FramingChecks {
    static func main() throws {
        var framing = VideoFraming()
        let size = CGSize(width: 400, height: 225)
        precondition(framing.frame(in: size) == CGRect(origin: .zero, size: size))
        framing.setZoom(2, focus: CGPoint(x: 0.75, y: 0.25))
        precondition(framing.frame(in: size).origin == CGPoint(x: -400, y: 0))
        framing.pan(by: CGSize(width: 100, height: -90), in: size)
        precondition(framing.frame(in: size).origin == CGPoint(x: -300, y: -90))
        let saved = try JSONEncoder().encode(framing)
        let restored = try JSONDecoder().decode(VideoFraming.self, from: saved)
        precondition(restored.frame(in: CGSize(width: 800, height: 450)).origin == CGPoint(x: -600, y: -180))
        framing.setZoom(100)
        precondition(framing.zoom == 6)
        for direction in [-1.0, 1.0] {
            framing.pan(by: CGSize(width: 9999 * direction, height: 9999 * direction), in: size)
            precondition(framing.frame(in: size).contains(CGRect(origin: .zero, size: size)))
        }
        framing.setZoom(0)
        precondition(framing == VideoFraming())

        let letterboxed = CGRect(x: 0, y: 50, width: 800, height: 450)
        framing.toggleZoom(at: CGPoint(x: 400, y: 10), in: letterboxed)
        precondition(framing == VideoFraming())
        framing.toggleZoom(at: CGPoint(x: 600, y: 162.5), in: letterboxed)
        precondition(framing.zoom == 2 && framing.center == CGPoint(x: 0.75, y: 0.25))

        let suite = "NanitFramingTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(saved, forKey: "pipFraming")
        precondition(FramingPreference.live.load(from: defaults) == VideoFraming())
        FramingPreference.live.save(framing, to: defaults)
        precondition(FramingPreference.pip.load(from: defaults) == restored)
        FramingPreference.pip.save(VideoFraming(), to: defaults)
        precondition(FramingPreference.live.load(from: defaults) == framing)
        framing.toggleZoom(at: .zero, in: letterboxed)
        precondition(framing == VideoFraming())
        print("Zoom, pan, resize, bounds, reset and independent Live View and PiP framing passed")
    }
}
