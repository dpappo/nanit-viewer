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
        print("Zoom, pan, resize, persistence, bounds and reset passed")
    }
}
