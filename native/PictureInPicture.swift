import SwiftUI
import AVKit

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
    @State private var framing = FramingPreference.pip.load()
    @State private var hovering = false
    @State private var interaction = Date()
    @State private var showControls = true
    @State private var paused = false

    var body: some View {
        FloatingSurface(player: model.player, framing: $framing, hovering: $hovering, interaction: $interaction)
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
                    ZoomControls(framing: $framing).tint(.white)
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
            .onChange(of: framing) { _, value in
                interaction = Date()
                FramingPreference.pip.save(value)
            }
    }
}

private struct FloatingSurface: NSViewRepresentable {
    let player: AVPlayer
    @Binding var framing: VideoFraming
    @Binding var hovering: Bool
    @Binding var interaction: Date

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                            owner: view, userInfo: nil))
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.update(player: player, framing: $framing)
        view.hovering = $hovering
        view.interaction = $interaction
    }

    final class Surface: CameraSurface {
        var hovering = Binding.constant(false)
        var interaction = Binding.constant(Date())

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseEntered(with event: NSEvent) { hovering.wrappedValue = true }
        override func mouseExited(with event: NSEvent) { hovering.wrappedValue = false }

        override func mouseDown(with event: NSEvent) {
            interaction.wrappedValue = Date()
            let point = convert(event.locationInWindow, from: nil)
            if event.clickCount == 2 {
                toggleZoom(at: point)
            } else if point.y < 40 || framing.wrappedValue.zoom == 1 {
                window?.performDrag(with: event)
            } else {
                super.mouseDown(with: event)
            }
        }
    }
}
