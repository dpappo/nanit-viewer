import SwiftUI
import AVKit

// Store the center in source coordinates so resizing keeps the same part of the crib in view.
struct VideoFraming: Equatable, Codable {
    static let zoomRange: ClosedRange<CGFloat> = 1...6
    private(set) var zoom: CGFloat = 1
    private(set) var center = CGPoint(x: 0.5, y: 0.5)

    mutating func setZoom(_ value: CGFloat, focus: CGPoint? = nil) {
        if let focus {
            center.x += (focus.x - 0.5) / zoom
            center.y += (focus.y - 0.5) / zoom
        }
        zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let margin = 0.5 / zoom
        center.x = min(max(center.x, margin), 1 - margin)
        center.y = min(max(center.y, margin), 1 - margin)
    }

    mutating func toggleZoom(at point: CGPoint, in rect: CGRect) {
        if zoom > 1 {
            self = VideoFraming()
        } else if rect.contains(point) {
            let focus = CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
            setZoom(2, focus: focus)
        }
    }

    mutating func pan(by delta: CGSize, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        center.x -= delta.width / (size.width * zoom)
        center.y -= delta.height / (size.height * zoom)
        setZoom(zoom)
    }

    func frame(in size: CGSize) -> CGRect {
        CGRect(x: size.width * (0.5 - center.x * zoom), y: size.height * (0.5 - center.y * zoom),
               width: size.width * zoom, height: size.height * zoom)
    }
}

enum FramingPreference: String {
    case live = "liveFraming"
    case pip = "pipFraming"

    func load(from defaults: UserDefaults = .standard) -> VideoFraming {
        guard let data = defaults.data(forKey: rawValue),
              var saved = try? JSONDecoder().decode(VideoFraming.self, from: data) else { return VideoFraming() }
        saved.setZoom(saved.zoom)
        return saved
    }

    func save(_ framing: VideoFraming, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(framing) { defaults.set(data, forKey: rawValue) }
    }
}

struct ZoomControls: View {
    @Binding var framing: VideoFraming

    var body: some View {
        HStack(spacing: 10) {
            Button("Zoom out", systemImage: "minus") { framing.setZoom(framing.zoom - 0.5) }
                .disabled(framing.zoom <= VideoFraming.zoomRange.lowerBound)
                .help("Zoom out")
            Slider(value: Binding(get: { framing.zoom }, set: { framing.setZoom($0) }),
                   in: VideoFraming.zoomRange)
                .accessibilityLabel("Zoom")
                .accessibilityValue(String(format: "%.1f×", framing.zoom))
                .help("Zoom in, then drag the video to pan")
            Button("Zoom in", systemImage: "plus") { framing.setZoom(framing.zoom + 0.5) }
                .disabled(framing.zoom >= VideoFraming.zoomRange.upperBound)
                .help("Zoom in")
            Button { framing = VideoFraming() } label: {
                Text(String(format: "%.1f×", framing.zoom)).monospacedDigit().frame(width: 38)
            }.help("Reset zoom").accessibilityLabel("Reset zoom")
        }
        .labelStyle(.iconOnly)
    }
}

class CameraSurface: NSView {
    private let video = AVPlayerLayer()
    private(set) var framing = Binding.constant(VideoFraming())
    private var dragPoint: CGPoint?
    override var isFlipped: Bool { true }
    var videoRect: CGRect { bounds }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        video.videoGravity = .resizeAspectFill
        layer?.addSublayer(video)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func update(player: AVPlayer?, framing: Binding<VideoFraming>) {
        self.framing = framing
        if video.player !== player { video.player = player }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let rect = videoRect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.isHidden = video.player == nil
        video.frame = framing.wrappedValue.frame(in: rect.size).offsetBy(dx: rect.minX, dy: rect.minY)
        CATransaction.commit()
    }

    func toggleZoom(at point: CGPoint) {
        framing.wrappedValue.toggleZoom(at: point, in: videoRect)
    }

    override func mouseDown(with event: NSEvent) {
        dragPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous = dragPoint, framing.wrappedValue.zoom > 1 else { return }
        let point = convert(event.locationInWindow, from: nil)
        dragPoint = point
        framing.wrappedValue.pan(by: CGSize(width: point.x - previous.x, height: point.y - previous.y),
                                 in: videoRect.size)
    }

    override func mouseUp(with event: NSEvent) { dragPoint = nil }

    override func magnify(with event: NSEvent) {
        framing.wrappedValue.setZoom(framing.wrappedValue.zoom * (1 + event.magnification))
    }
}
