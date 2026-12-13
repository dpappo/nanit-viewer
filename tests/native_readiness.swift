import Foundation
@main struct ReadinessChecks {
    static func main() {
        precondition(readinessMatches(["app_id":"personal-nanit-viewer", "instance_id":"ours"], instanceId:"ours"))
        precondition(!readinessMatches(["app_id":"personal-nanit-viewer", "instance_id":"other"], instanceId:"ours"))
        precondition(!readinessMatches(["app_id":"other", "instance_id":"ours"], instanceId:"ours"))
        precondition(!readinessMatches(["app_id":"personal-nanit-viewer"], instanceId:"ours"))
        let base = URL(string: "http://127.0.0.1:8765")!
        let valid = StreamInfo(state:"playing",transport:"local",error:"",note:"",generation:7,playlist:"/media/index.m3u8")
        precondition(playbackURL(for: valid, baseURL:base)?.absoluteString == "http://127.0.0.1:8765/media/index.m3u8?session=7")
        let foreign = StreamInfo(state:"playing",transport:"cloud",error:"",note:"",generation:7,playlist:"https://example.com/private")
        precondition(playbackURL(for: foreign, baseURL:base) == nil)
        let waiting = StreamInfo(state:"connecting",transport:"local",error:"",note:"",generation:7,playlist:nil)
        precondition(playbackURL(for: waiting, baseURL:base) == nil)
        print("7 native readiness and playback checks passed")
    }
}
