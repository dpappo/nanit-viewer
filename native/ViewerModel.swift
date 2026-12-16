import AppKit
import AVKit
import Combine

@MainActor final class ViewerModel: ObservableObject {
    @Published var status = ViewerStatus.empty
    @Published var serviceReady = false
    @Published var serviceError = ""
    @Published var actionError = ""
    @Published private var pollingError = ""
    @Published var busy = false
    @Published var selectedCamera: String?
    @Published var mode = "auto"
    @Published var muted = true
    @Published var volume: Float = 1 { didSet { player.volume = volume } }
    @Published private(set) var paused = false
    @Published var quality = ""
    let player = AVPlayer()
    private let baseURL = URL(string:"http://127.0.0.1:8765")!
    private let instanceId: String
    private let session: URLSession
    private var service: Process?
    private var polling: Task<Void, Never>?
    private var playerGeneration: Int?
    private var observations = Set<AnyCancellable>()
    private var terminating = false
    private var sleeping = false
    private var sleepCycle = 0
    private var resumeCamera: String?

    init(instanceId:String = UUID().uuidString, configuration:URLSessionConfiguration = .ephemeral) {
        self.instanceId = instanceId
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 25
        session = URLSession(configuration:configuration)
        player.isMuted = true
    }

    var camera: CameraInfo? { status.cameras.first { $0.uid == selectedCamera } }
    var canRetryService: Bool { service?.isRunning != true && !terminating }
    var error: String {
        [actionError, status.stream.error, status.error, pollingError].first { !$0.isEmpty } ?? ""
    }
    var connection: String {
        if status.stream.state == "playing" { return status.stream.transport == "local" ? "Wi-Fi" : "Cloud" }
        return status.stream.state == "connecting" ? "Connecting" : "Connected"
    }

    func startService() {
        guard canRetryService else { return }
        serviceError = ""
        let process = Process()
        process.arguments = ["-m","nanit_viewer.app","--port","8765","--instance-id",instanceId,"--watch-stdin"]
        process.standardInput = Pipe()
        var environment = ProcessInfo.processInfo.environment
        if let runtime = Bundle.main.resourceURL?.appendingPathComponent("runtime"),
           FileManager.default.isExecutableFile(atPath:runtime.appendingPathComponent("bin/python3").path) {
            let data = FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0]
                .appendingPathComponent("Nanit Viewer")
            process.executableURL = runtime.appendingPathComponent("bin/python3")
            process.currentDirectoryURL = runtime
            // Ignore user Python packages and keep the signed bundle read-only.
            process.arguments = ["-I","-B"] + (process.arguments ?? []) + ["--data-dir",data.path]
            environment["PATH"] = runtime.appendingPathComponent("bin").path + ":/usr/bin:/bin"
        } else if let resource = Bundle.main.url(forResource:"project-path",withExtension:"txt"),
                  let path = try? String(contentsOf:resource,encoding:.utf8) {
            let project = URL(fileURLWithPath:path.trimmingCharacters(in:.whitespacesAndNewlines))
            process.executableURL = project.appendingPathComponent(".venv/bin/python")
            process.currentDirectoryURL = project
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        } else {
            serviceError = "The viewer is incomplete. Reinstall the app or rebuild it from source."
            return
        }
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self = self, self.service === finished, !self.terminating else { return }
                self.polling?.cancel()
                self.service = nil
                self.resumeCamera = nil
                self.serviceReady = false
                self.clearPlayback()
                self.serviceError = "The local viewer service stopped. Close any other viewers and try again."
            }
        }
        do { try process.run(); service = process }
        catch { serviceError = "The viewer could not start. Reinstall the app or run setup.command for a source build."; return }
        polling = Task {
            for _ in 0..<80 {
                if Task.isCancelled || !process.isRunning { return }
                if let data = try? await request("status"),
                   let object = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
                   readinessMatches(object,instanceId:instanceId),
                   let decoded = try? JSONDecoder().decode(ViewerStatus.self,from:data) {
                    serviceReady = true
                    apply(decoded)
                    await pollStatus()
                    return
                }
                try? await Task.sleep(for:.milliseconds(500))
            }
            serviceError = "The viewer took too long to start. Close the app and try again."
        }
    }

    private func request(_ endpoint:String, body:[String:String]? = nil) async throws -> Data {
        var request = URLRequest(url:baseURL.appendingPathComponent("api/" + endpoint))
        if let body = body {
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject:body)
        }
        let (data,response) = try await session.data(for:request)
        guard let response = response as? HTTPURLResponse else {
            throw ViewerAPIError(message:"The local viewer did not respond.")
        }
        guard (200..<300).contains(response.statusCode) else {
            let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
            throw ViewerAPIError(message:object?["error"] as? String ?? "The request failed. Please try again.")
        }
        return data
    }

    private func pollStatus() async {
        while !Task.isCancelled && serviceReady {
            try? await Task.sleep(for:.seconds(1))
            if Task.isCancelled { return }
            if sleeping { continue }
            try? await refresh()
        }
    }

    func refresh() async throws {
        let cycle = sleepCycle
        do {
            let data = try await request("status")
            // An in-flight response from before sleep cannot authorize a wake reconnect.
            guard cycle == sleepCycle else { return }
            let next = try JSONDecoder().decode(ViewerStatus.self,from:data)
            guard next.instance_id == instanceId else { throw ViewerAPIError(message:"Another viewer owns this connection.") }
            apply(next)
        } catch {
            pollingError = "Reconnecting to the local viewer…"
            throw error
        }
    }

    func systemWillSleep() {
        guard !sleeping else { return }
        sleeping = true
        sleepCycle += 1
        if serviceReady && status.authenticated && status.stream.active && !busy {
            resumeCamera = selectedCamera
        }
        clearPlayback()
    }

    func systemDidWake() {
        // Wait for a fresh status from our own helper before restarting the stream.
        sleeping = false
    }

    private func clearPlayback() {
        observations.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        playerGeneration = nil
        quality = ""
    }

    private func apply(_ next:ViewerStatus) {
        guard !terminating, !Task.isCancelled else { return }
        pollingError = ""
        status = next
        if !next.cameras.contains(where:{$0.uid == selectedCamera}) { selectedCamera = next.cameras.first?.uid }
        guard !sleeping else { return }
        if let resume = resumeCamera {
            resumeCamera = nil
            if next.authenticated, resume == selectedCamera, next.stream.active || next.stream.state == "error", !busy {
                startStream(camera: resume)
                return
            }
        }
        if let url = playbackURL(for:next.stream,baseURL:baseURL) {
            if playerGeneration != next.stream.generation {
                observations.removeAll()
                playerGeneration = next.stream.generation
                let item = AVPlayerItem(url:url)
                item.preferredForwardBufferDuration = 2
                item.publisher(for:\.presentationSize).receive(on:DispatchQueue.main).sink { [weak self, weak item] size in
                    guard let item, self?.player.currentItem === item else { return }
                    if size.height > 0, let height = Int(exactly: size.height.rounded()) {
                        self?.quality = "\(height)p"
                    }
                }.store(in:&observations)
                item.publisher(for:\.status).receive(on:DispatchQueue.main).sink { [weak self, weak item] state in
                    if state == .failed, let item, self?.player.currentItem === item {
                        self?.actionError = "Video playback was interrupted. Choose Reconnect to try again."
                    }
                }.store(in:&observations)
                player.replaceCurrentItem(with:item)
                player.isMuted = muted
                if !paused { player.play() }
            }
        } else if playerGeneration != nil {
            clearPlayback()
        }
    }

    private func perform(_ work:@escaping () async throws -> Void) {
        guard !busy, serviceReady else { return }
        busy = true
        actionError = ""
        Task {
            do { try await work(); try await refresh() }
            catch let error as ViewerAPIError { actionError = error.message }
            catch { actionError = "The connection failed. Please try again." }
            busy = false
        }
    }

    func login(email:String,password:String) {
        perform { _ = try await self.request("login",body:["email":email,"password":password]) }
    }
    func verify(code:String) {
        perform { _ = try await self.request("login",body:["mfa_code":code]) }
    }
    func logout() {
        resumeCamera = nil
        player.pause()
        perform { _ = try await self.request("logout",body:[:]) }
    }
    func start() {
        guard let selected = selectedCamera else { return }
        resumeCamera = nil
        paused = false
        startStream(camera: selected)
    }
    private func startStream(camera: String) {
        perform { _ = try await self.request("start",body:["camera_uid":camera,"mode":self.mode]) }
    }
    func stop() {
        resumeCamera = nil
        paused = false
        player.pause()
        perform { _ = try await self.request("stop",body:[:]) }
    }
    func selectionChanged() { if status.stream.active { start() } }
    func toggleMute() { muted.toggle(); player.isMuted = muted }
    func togglePlayback() {
        paused.toggle()
        if paused { player.pause() } else { player.play() }
    }

    func shutdown(completion:@escaping () -> Void) {
        terminating = true
        serviceReady = false
        polling?.cancel()
        clearPlayback()
        guard let process = service, process.isRunning else { completion(); return }
        process.terminate()
        Task {
            let deadline = Date().addingTimeInterval(18)
            while process.isRunning && Date() < deadline { try? await Task.sleep(for:.milliseconds(100)) }
            if process.isRunning { kill(process.processIdentifier,SIGKILL) }
            completion()
        }
    }
}
