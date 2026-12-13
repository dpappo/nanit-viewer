import Foundation

struct CameraInfo: Decodable, Identifiable, Hashable {
    let uid: String
    let baby_uid: String
    let name: String
    let online: Bool?
    var id: String { uid }
}

struct StreamInfo: Decodable {
    let state: String
    let transport: String
    let error: String
    let note: String
    let generation: Int
    let playlist: String?
    var active: Bool { state == "playing" || state == "connecting" }
    static let stopped = StreamInfo(state:"stopped",transport:"",error:"",note:"",generation:0,playlist:nil)
}

struct ViewerStatus: Decodable {
    let app_id: String
    let instance_id: String
    let authenticated: Bool
    let mfa_required: Bool
    let error: String
    let cameras: [CameraInfo]
    let stream: StreamInfo
    static let empty = ViewerStatus(app_id:"",instance_id:"",authenticated:false,mfa_required:false,error:"",cameras:[],stream:.stopped)
}

func playbackURL(for stream: StreamInfo, baseURL: URL) -> URL? {
    guard stream.state == "playing", stream.playlist == "/media/index.m3u8" else { return nil }
    var components = URLComponents(url:baseURL.appendingPathComponent("media/index.m3u8"), resolvingAgainstBaseURL:false)!
    components.queryItems = [URLQueryItem(name:"session",value:String(stream.generation))]
    return components.url
}

struct ViewerAPIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
