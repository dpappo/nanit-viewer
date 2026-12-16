import SwiftUI
import AVKit

struct ViewerRoot: View {
    @ObservedObject var model:ViewerModel
    @StateObject private var pip = PictureInPicture()
    private var canFloat: Bool {
        model.serviceReady && model.status.authenticated && model.status.stream.state == "playing"
    }
    @State private var showingSettings = false

    var body: some View {
        Group {
            if !model.serviceReady { ServiceView(model:model) }
            else if !model.status.authenticated { SignInView(model:model) }
            else { LiveView(model:model) }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color(nsColor:.windowBackgroundColor))
        .navigationTitle(model.camera?.name ?? "Nanit")
        .navigationSubtitle(model.status.authenticated ? "Nanit" : "Your camera, on your Mac")
        .toolbar {
            if model.status.authenticated {
                ToolbarItemGroup(placement:.primaryAction) {
                    Button { pip.toggle(model: model) } label: {
                        Label(pip.isOpen ? "Close Picture in Picture" : "Picture in Picture",
                              systemImage: pip.isOpen ? "pip.exit" : "pip.enter")
                    }
                    .help(pip.isOpen ? "Close Picture in Picture" : "Picture in Picture")
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(!canFloat)
                    Button(action:model.toggleMute) { Image(systemName:model.muted ? "speaker.slash" : "speaker.wave.2") }
                        .help(model.muted ? "Turn on audio" : "Mute audio").disabled(model.status.stream.state != "playing")
                    if model.status.stream.active {
                        Button(action:model.stop) { Label("Stop Live View",systemImage:"stop") }.disabled(model.busy)
                    } else {
                        Button(action:model.start) { Label("Start Live View",systemImage:"play") }.disabled(model.busy || model.camera == nil)
                    }
                }
                ToolbarItem(placement:.primaryAction) {
                    Button { showingSettings.toggle() } label: { Label("Settings",systemImage:"gearshape") }
                        .help("Settings")
                        .popover(isPresented:$showingSettings,arrowEdge:.bottom) {
                            ViewerSettings(model:model)
                        }
                }
            }
        }
        .onChange(of: canFloat) { if !canFloat { pip.close() } }
        .onDisappear { pip.close() }
        .onChange(of:model.mode) { model.selectionChanged() }
        .onChange(of:model.status.authenticated) { if !model.status.authenticated { showingSettings = false } }
    }
}

struct ViewerSettings: View {
    @ObservedObject var model:ViewerModel
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Text("Settings").font(.headline)
            VStack(alignment:.leading,spacing:8) {
                Picker("Connection",selection:$model.mode) {
                    Text("Automatic").tag("auto")
                    Text("Wi-Fi Only").tag("local")
                    Text("Cloud").tag("cloud")
                }.pickerStyle(.menu).disabled(model.busy)
                Text("Automatic tries Wi-Fi first, then connects through Nanit’s cloud.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                Label("Private on this Mac",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Sign Out",action:model.logout).buttonStyle(.borderless).disabled(model.busy)
            }
        }.padding(20).frame(width:300)
    }
}

struct ServiceView: View {
    @ObservedObject var model:ViewerModel
    var body:some View {
        VStack(spacing:16) {
            Image(systemName:"video.fill").font(.system(size:42,weight:.light)).foregroundStyle(.secondary)
            if model.serviceError.isEmpty {
                Text("Opening your viewer…").font(.title3).fontWeight(.medium)
                ProgressView().controlSize(.small)
            } else {
                Text("Couldn’t open the viewer").font(.title3).fontWeight(.medium)
                Text(model.serviceError).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth:340)
                if model.canRetryService {
                    Button("Try Again", action: model.startService).buttonStyle(.borderedProminent)
                }
            }
        }.padding(32)
    }
}

struct SignInView: View {
    @ObservedObject var model:ViewerModel
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            Image(systemName:"video.fill").font(.system(size:30)).foregroundStyle(.tint)
            VStack(alignment:.leading,spacing:8) {
                Text(model.status.mfa_required ? "Verify your account" : "Sign in to Nanit").font(.system(size:25,weight:.semibold))
                Text(model.status.mfa_required ? "Enter the verification code sent by Nanit." : "Use the account paired with your camera.").foregroundStyle(.secondary)
            }
            if model.status.mfa_required {
                TextField("Verification code",text:$code).textFieldStyle(.roundedBorder).controlSize(.large)
                Button("Continue") { let value=code; code=""; model.verify(code:value) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(model.busy || code.isEmpty)
                Button("Back to Sign In",action:model.logout).buttonStyle(.borderless).disabled(model.busy)
            } else {
                VStack(spacing:12) {
                    TextField("Email address",text:$email).textContentType(.username)
                    SecureField("Password",text:$password).textContentType(.password)
                }.textFieldStyle(.roundedBorder).controlSize(.large)
                Button(model.busy ? "Signing In…" : "Sign In") {
                    let value=password; password=""; model.login(email:email.trimmingCharacters(in:.whitespacesAndNewlines),password:value)
                }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(model.busy || email.isEmpty || password.isEmpty)
            }
            if !model.error.isEmpty { Text(model.error).font(.callout).foregroundStyle(.red).accessibilityLabel(model.error) }
            Text("Your password is used to sign in to Nanit. It isn’t saved by this app.").font(.caption).foregroundStyle(.secondary)
        }.frame(width:320).padding(40)
    }
}

// A live HLS playlist can lose its seekable range when the Mac sleeps. Render
// the feed directly so AVKit never builds a timeline from that invalid range.
private struct LivePlayerView: NSViewRepresentable {
    let player: AVPlayer
    @Binding var framing: VideoFraming

    final class Surface: CameraSurface {
        weak var player: AVPlayer?

        override var videoRect: CGRect {
            guard let size = player?.currentItem?.presentationSize, size.width > 0, size.height > 0 else {
                return bounds
            }
            return AVMakeRect(aspectRatio: size, insideRect: bounds)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                toggleZoom(at: convert(event.locationInWindow, from: nil))
            } else {
                super.mouseDown(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.player = player
        view.update(player: player, framing: $framing)
    }
}

private struct LiveFeed: View {
    @ObservedObject var model: ViewerModel
    @Binding var framing: VideoFraming
    let fullScreen: Bool
    @State private var showControls = true
    @State private var interaction = Date()

    var body: some View {
        LivePlayerView(player: model.player, framing: $framing)
            .background(.black)
            .overlay(alignment: .bottom) {
                HStack(spacing: 14) {
                    Button(model.paused ? "Play" : "Pause", systemImage: model.paused ? "play.fill" : "pause.fill",
                           action: model.togglePlayback)
                        .keyboardShortcut(.space, modifiers: [])
                        .help(model.paused ? "Play" : "Pause")
                    Button(model.muted ? "Turn on audio" : "Mute audio",
                           systemImage: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           action: model.toggleMute)
                        .help(model.muted ? "Turn on audio" : "Mute audio")
                    Slider(value: $model.volume, in: 0...1)
                        .frame(width: 90)
                        .accessibilityLabel("Volume")
                        .onChange(of: model.volume) { _, volume in
                            if volume > 0 && model.muted { model.toggleMute() }
                        }
                    if fullScreen {
                        ZoomControls(framing: $framing).frame(width: 210)
                    }
                    Button(fullScreen ? "Exit Full Screen" : "Enter Full Screen",
                           systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                        NSApp.mainWindow?.toggleFullScreen(nil)
                    }.help(fullScreen ? "Exit Full Screen" : "Enter Full Screen")
                }
                .labelStyle(.iconOnly).buttonStyle(.plain)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).tint(.white)
                .padding(.horizontal, 18).frame(height: 40)
                .background(.black.opacity(0.72), in: Capsule())
                .padding(16)
                .opacity(showControls || model.paused ? 1 : 0)
                .allowsHitTesting(showControls || model.paused)
            }
            .onContinuousHover { phase in
                if case .active = phase { interaction = Date() }
            }
            .task(id: interaction) {
                showControls = true
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { showControls = false }
            }
    }
}

struct LiveView:View {
    @ObservedObject var model:ViewerModel
    @State private var framing = FramingPreference.live.load()
    @State private var fullScreen = false

    var body: some View {
        Group {
            if fullScreen && model.status.stream.state == "playing" {
                LiveFeed(model: model, framing: $framing, fullScreen: true).ignoresSafeArea()
            } else {
                windowContent
            }
        }
        .onAppear { fullScreen = NSApp.mainWindow?.styleMask.contains(.fullScreen) == true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            fullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            fullScreen = false
        }
        .onChange(of: framing) { _, value in FramingPreference.live.save(value) }
    }

    private var windowContent: some View {
        GeometryReader { geometry in
            let reservedHeight:CGFloat = 84 + (model.error.isEmpty ? 0 : 52) + (model.status.stream.note.isEmpty ? 0 : 28)
            let videoWidth = min(geometry.size.width,max(160,geometry.size.height - reservedHeight) * 16 / 9)
            VStack(alignment:.leading,spacing:16) {
            HStack(alignment:.center) {
                Text("Live View").font(.system(size:19,weight:.semibold))
                Spacer()
                if model.status.stream.state == "playing" {
                    ZoomControls(framing: $framing)
                        .frame(width: 220)
                        .buttonStyle(.borderless)
                        .padding(.trailing, 8)
                }
                HStack(spacing:6) {
                    Circle().fill(model.status.stream.state == "playing" ? Color.green : Color.secondary.opacity(0.5)).frame(width:5,height:5)
                    Text(model.connection).font(.caption)
                }.padding(.horizontal,10).padding(.vertical,6).background(.quaternary,in:Capsule())
            }
            ZStack {
                RoundedRectangle(cornerRadius:16).fill(Color(nsColor:.controlBackgroundColor))
                if model.status.stream.state == "playing" {
                    LiveFeed(model: model, framing: $framing, fullScreen: false)
                } else {
                    VStack(spacing:13) {
                        if model.status.stream.state == "connecting" { ProgressView().controlSize(.small) }
                        else { Image(systemName:"video").font(.system(size:40,weight:.ultraLight)).foregroundStyle(.secondary) }
                        Text(model.status.stream.state == "connecting" ? "Connecting to your camera…" : model.status.stream.state == "error" ? "Connection interrupted" : "Live view is paused").font(.headline).fontWeight(.medium)
                        if !model.status.stream.active {
                            Button(model.status.stream.state == "error" ? "Reconnect" : "Start Live View",action:model.start)
                                .buttonStyle(.borderedProminent).disabled(model.busy || model.camera == nil)
                        }
                    }.padding(24)
                }
            }.frame(width:videoWidth,height:videoWidth * 9 / 16).clipShape(RoundedRectangle(cornerRadius:16))
                .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(.primary.opacity(0.06),lineWidth:0.5))
                .shadow(color:.black.opacity(0.04),radius:16,y:8)
            HStack {
                Label(model.status.stream.state == "playing" ? (model.status.stream.transport == "local" ? "Wi-Fi connection" : "Cloud connection") : "Live video and audio",systemImage:model.status.stream.transport == "cloud" ? "cloud" : "wifi")
                Spacer()
                Text(model.quality).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
            if !model.error.isEmpty {
                HStack(alignment:.top,spacing:8) {
                    Image(systemName:"exclamationmark.circle")
                    Text(model.error)
                    Spacer()
                    Button("Reconnect",action:model.start).buttonStyle(.borderless).disabled(model.busy)
                }.font(.callout).foregroundStyle(.secondary)
            }
            if !model.status.stream.note.isEmpty { Text(model.status.stream.note).font(.caption).foregroundStyle(.secondary) }
            }.frame(width:videoWidth).frame(maxWidth:.infinity,maxHeight:.infinity)
        }.padding(24)
    }
}
