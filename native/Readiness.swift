import Foundation

func readinessMatches(_ status: [String: Any], instanceId: String) -> Bool {
    status["app_id"] as? String == "personal-nanit-viewer" &&
    status["instance_id"] as? String == instanceId
}
