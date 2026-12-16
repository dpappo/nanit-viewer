import Foundation
import AVKit

final class StatusProtocol: URLProtocol {
    static var failing = true
    static var state = "stopped"
    static var starts = 0
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path == "/api/start" {
            Self.starts += 1
            Self.state = "connecting"
        }
        let body = Self.failing ? #"{"error":"Temporary outage"}"# : """
        {"app_id":"personal-nanit-viewer","instance_id":"owned-service","authenticated":true,
         "mfa_required":false,"error":"","cameras":[{"uid":"demo","baby_uid":"test","name":"Demo"}],
         "stream":{"state":"\(Self.state)","transport":"","error":"","note":"","generation":0,"playlist":null}}
        """
        let response = HTTPURLResponse(url:request.url!,statusCode:Self.failing ? 503 : 200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct RecoveryChecks {
    @MainActor static func main() async throws {
        // A recovered status request must clear its warning without hiding playback errors.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StatusProtocol.self]
        let model = ViewerModel(instanceId:"owned-service",configuration:configuration)
        do { try await model.refresh(); preconditionFailure("Failed status must throw") }
        catch { precondition(!model.error.isEmpty) }
        StatusProtocol.failing = false
        try await model.refresh()
        precondition(model.status.authenticated)
        precondition(model.error.isEmpty,"Recovered connection must clear its warning")
        model.actionError = "Playback needs reconnecting"
        try await model.refresh()
        precondition(model.error == "Playback needs reconnecting")
        print("Native status recovery and playback-error preservation passed")

        model.serviceReady = true
        model.systemWillSleep()
        model.systemDidWake()
        try await model.refresh()
        precondition(!model.busy && StatusProtocol.starts == 0, "Idle viewers must stay idle")

        StatusProtocol.state = "playing"
        try await model.refresh()
        model.player.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: "/dev/null")))
        model.togglePlayback()
        model.systemWillSleep()
        model.systemWillSleep()
        precondition(model.player.currentItem == nil && model.player.rate == 0)
        StatusProtocol.state = "error"
        try await model.refresh()
        precondition(!model.busy && StatusProtocol.starts == 0)
        model.systemDidWake()
        model.systemDidWake()
        try await model.refresh()
        for _ in 0..<100 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
        try await model.refresh()
        precondition(!model.busy && StatusProtocol.starts == 1, "Resume only once after wake")
        precondition(model.paused && model.muted && model.player.rate == 0)

        model.systemWillSleep()
        StatusProtocol.state = "stopped"
        model.systemDidWake()
        try await model.refresh()
        precondition(!model.busy && StatusProtocol.starts == 1, "Respect a stop from another client")
        print("Sleep teardown, wake reconnect, paused playback and stopped viewer checks passed")
    }
}
