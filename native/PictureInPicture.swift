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

@MainActor final class PictureInPicture: ObservableObject {
    @Published private var panel: NSPanel?
    var isOpen: Bool { panel != nil }

    func toggle(model: ViewerModel) {
        if isOpen { close(); return }
        guard let screen = NSApp.mainWindow?.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let frame = NSRect(x: area.maxX - 420, y: area.minY + 20, width: 400, height: 225)
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .resizable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Nanit Picture in Picture"
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 272, height: 153)
        window.contentAspectRatio = NSSize(width: 16, height: 9)
        window.setFrameAutosaveName("NanitPictureInPicture")
        let host = NSHostingView(rootView: FloatingFeed(model: model) { [weak self] in self?.close() })
        host.sizingOptions = []
        window.contentView = host
        panel = window
        window.orderFrontRegardless()
    }

    func close() {
        panel?.close()
        panel = nil
    }
}

private struct FloatingFeed: View {
    @ObservedObject var model: ViewerModel
    let close: () -> Void
    @AppStorage("pipFraming") private var savedFraming = Data()
    @State private var framing = VideoFraming()
    @State private var hovering = false
    @State private var interaction = Date()
    @State private var showControls = true
    @State private var paused = false

    var body: some View {
        CameraSurface(player: model.player, framing: $framing, hovering: $hovering, interaction: $interaction)
            .background(.black)
            .overlay(alignment: .top) {
                HStack {
                    Button("Close Picture in Picture", systemImage: "xmark", action: close)
                    Spacer()
                    Capsule().frame(width: 42, height: 5).opacity(0.8)
                        .allowsHitTesting(false)
                    Spacer()
                    Button(model.muted ? "Turn on audio" : "Mute audio",
                           systemImage: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           action: model.toggleMute)
                }
                .padding(12)
                .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false))
                .opacity(hovering || showControls ? 1 : 0)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 10) {
                    Button(paused ? "Play" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                        if paused { model.player.play() } else { model.player.pause() }
                    }
                    Button("Zoom out", systemImage: "minus") { framing.setZoom(framing.zoom - 0.5) }
                        .disabled(framing.zoom <= 1)
                    Slider(value: Binding(get: { framing.zoom }, set: { framing.setZoom($0) }),
                           in: VideoFraming.zoomRange)
                        .accessibilityLabel("Zoom")
                        .accessibilityValue(String(format: "%.1f×", framing.zoom))
                        .help("Zoom in, then drag the video to pan")
                        .tint(.white)
                    Button("Zoom in", systemImage: "plus") { framing.setZoom(framing.zoom + 0.5) }
                        .disabled(framing.zoom >= VideoFraming.zoomRange.upperBound)
                    Button { framing = VideoFraming() } label: {
                        Text(String(format: "%.1f×", framing.zoom)).monospacedDigit().frame(width: 38)
                    }.help("Reset zoom").accessibilityLabel("Reset zoom")
                }
                .padding(.horizontal, 14).frame(maxWidth: 320, minHeight: 36)
                .background(.black.opacity(0.68), in: Capsule())
                .padding(10)
                .opacity(hovering || showControls || paused ? 1 : 0)
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.white)
            .font(.system(size: 14, weight: .semibold))
            .environment(\.colorScheme, .dark)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .animation(.easeOut(duration: 0.15), value: hovering || showControls)
            .task(id: interaction) {
                showControls = true
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { showControls = false }
            }
            .onReceive(model.player.publisher(for: \.rate)) { paused = $0 == 0 }
            .onAppear {
                if var saved = try? JSONDecoder().decode(VideoFraming.self, from: savedFraming) {
                    saved.setZoom(saved.zoom)
                    framing = saved
                }
            }
            .onChange(of: framing) { _, value in
                interaction = Date()
                if let data = try? JSONEncoder().encode(value) { savedFraming = data }
            }
    }
}

private struct CameraSurface: NSViewRepresentable {
    let player: AVPlayer
    @Binding var framing: VideoFraming
    @Binding var hovering: Bool
    @Binding var interaction: Date

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        view.video.player = player
        view.video.videoGravity = .resizeAspectFill
        view.layer?.addSublayer(view.video)
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                            owner: view, userInfo: nil))
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.framing = $framing
        view.hovering = $hovering
        view.interaction = $interaction
        view.needsLayout = true
    }

    final class Surface: NSView {
        let video = AVPlayerLayer()
        var framing = Binding.constant(VideoFraming())
        var hovering = Binding.constant(false)
        var interaction = Binding.constant(Date())
        private var dragPoint: CGPoint?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseEntered(with event: NSEvent) { hovering.wrappedValue = true }
        override func mouseExited(with event: NSEvent) { hovering.wrappedValue = false }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video.frame = framing.wrappedValue.frame(in: bounds.size)
            CATransaction.commit()
        }

        override func mouseDown(with event: NSEvent) {
            interaction.wrappedValue = Date()
            let point = convert(event.locationInWindow, from: nil)
            dragPoint = nil
            if event.clickCount == 2 {
                let focus = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
                framing.wrappedValue.setZoom(framing.wrappedValue.zoom > 1 ? 1 : 2, focus: focus)
            } else if point.y < 40 || framing.wrappedValue.zoom == 1 {
                window?.performDrag(with: event)
            } else {
                dragPoint = point
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let previous = dragPoint else { return }
            let point = convert(event.locationInWindow, from: nil)
            dragPoint = point
            framing.wrappedValue.pan(by: CGSize(width: point.x - previous.x, height: point.y - previous.y),
                                     in: bounds.size)
        }

        override func magnify(with event: NSEvent) {
            framing.wrappedValue.setZoom(framing.wrappedValue.zoom * (1 + event.magnification))
        }
    }
}
