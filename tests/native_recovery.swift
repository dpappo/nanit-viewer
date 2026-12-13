import Foundation
import AVKit

final class StatusProtocol: URLProtocol {
    static var failing = true
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body = Self.failing ? #"{"error":"Temporary outage"}"# : #"{"app_id":"personal-nanit-viewer","instance_id":"owned-service","authenticated":true,"mfa_required":false,"error":"","cameras":[],"stream":{"state":"stopped","transport":"","error":"","note":"","generation":0,"playlist":null}}"#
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
    }
}
