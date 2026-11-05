import Cocoa
import Foundation

let urlA = "https://a.example/test"
let urlB = "https://b.example/test"

enum ApiRequestTransport {
    static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        // Numeric fixture dates isolate model tests from transport date formatting.
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

func proxy(_ name: String, type: String = "Shadowsocks", url: String? = nil,
           status: String? = nil, children: [String]? = nil, delay: Int = 100) -> [String: Any] {
    let history: [[String: Any]] = [["time": 1_700_000_000, "delay": delay]]
    var value: [String: Any] = [
        "name": name, "type": type, "history": history,
        "udp": false, "xudp": false, "tfo": false,
        "extra": [urlA: ["alive": true, "history": history]],
    ]
    value["testUrl"] = url
    value["expectedStatus"] = status
    value["all"] = children
    return value
}

func makeResponse(firstURL: String? = urlA, firstStatus: String? = "204",
                  secondURL: String? = urlB, secondStatus: String? = "200/401/403",
                  ownURL: String? = nil, ownStatus: String? = nil) -> ClashProxyResp {
    let entries = [
        proxy("selector", type: "Selector", url: ownURL, status: ownStatus, children: ["autoA", "autoB", "node"]),
        proxy("autoA", type: "URLTest", url: firstURL, status: firstStatus, children: ["node"]),
        proxy("autoB", type: "URLTest", url: secondURL, status: secondStatus, children: ["node"]),
        proxy("node"),
    ]
    let map = Dictionary(uniqueKeysWithValues: entries.map { ($0["name"] as! String, $0) })
    return ClashProxyResp(try! JSONSerialization.data(withJSONObject: ["proxies": map]))
}

enum ApiRequest {
    static var cache: ClashProxyResp?

    static func getMergedProxyData() async -> ClashProxyResp {
        let response = makeResponse()
        cache = response
        return response
    }
}

@main
struct BenchmarkTests {
    static var failures = 0
    static var checks = 0

    static func check(_ condition: Bool, _ name: String) {
        checks += 1
        if condition {
            print("PASS \(name)")
        } else {
            failures += 1
            print("FAIL \(name)")
        }
    }

    static func main() async throws {
        let ordinary = makeResponse()
        check(ordinary.proxiesMap["node"]?.enclosingResp === ordinary, "ordinary node keeps response context")
        check(ordinary.proxiesMap["selector"]?.displayTestUrl == urlA, "selector inherits first automatic URL")
        check(ordinary.proxiesMap["selector"]?.displayExpectedStatus == "204", "selector inherits matching status")

        let missingStatus = makeResponse(firstStatus: nil)
        check(missingStatus.proxiesMap["selector"]?.displayExpectedStatus == nil,
              "missing status does not borrow another URL's status")
        let missingURL = makeResponse(firstURL: nil, firstStatus: "500")
        check(missingURL.proxiesMap["selector"]?.displayTestUrl == urlB, "skip automatic group without URL")
        check(missingURL.proxiesMap["selector"]?.displayExpectedStatus == "200/401/403",
              "status comes from the automatic group supplying URL")
        let ownURL = makeResponse(ownURL: urlB)
        check(ownURL.proxiesMap["selector"]?.displayExpectedStatus == "200/401/403",
              "explicit URL inherits only a matching child's status")
        let unmatchedURL = makeResponse(ownURL: "https://unmatched.example/test")
        check(unmatchedURL.proxiesMap["selector"]?.displayExpectedStatus == nil,
              "unmatched explicit URL does not inherit unrelated status")
        let ownStatus = makeResponse(ownURL: urlB, ownStatus: "403")
        check(ownStatus.proxiesMap["selector"]?.displayExpectedStatus == "403", "explicit status takes priority")
        let noURL = makeResponse(firstURL: nil, secondURL: nil)
        check(noURL.proxiesMap["selector"]?.displayExpectedStatus == nil, "no inherited status without a URL")

        for vehicle in ["HTTP", "File", "Inline"] {
            let response = makeResponse()
            for delay in [250, 300] {
                let payload: [String: Any] = ["providers": ["fixture": [
                    "name": "fixture", "type": "Proxy", "vehicleType": vehicle,
                    "proxies": [proxy("node", delay: delay)],
                ]]]
                let providers = try ApiRequestTransport.makeJSONDecoder().decode(
                    ClashProviderResp.self, from: JSONSerialization.data(withJSONObject: payload)
                )
                response.updateProvider(providers)
                let node = response.proxiesMap["node"]!
                check(node.enclosingResp === response, "\(vehicle) refresh \(delay) keeps response context")
                check(node.enclosingProvider?.name == "fixture", "\(vehicle) refresh \(delay) keeps provider")
                let group = node.enclosingResp?.proxiesMap["selector"]
                check(group?.latestBatchHistory(for: node, testUrl: urlA)?.delayInt == delay,
                      "\(vehicle) refresh \(delay) can resolve group latency")
            }
        }

        let menu = MenuProbe(ordinary.proxiesMap["selector"]!)
        // The runner inserts the production accessor for current or baseline sources.
        // SNAPSHOT_CHECK

        let target = MenuItemProbe("selector", url: urlA)
        let otherURL = MenuItemProbe("selector", url: urlB)
        let otherGroup = MenuItemProbe("autoB", url: urlB)
        let sameURLGroup = MenuItemProbe("autoA", url: urlA)
        let otherNode = MenuItemProbe("selector", url: urlA, node: "another-node")
        let items = [target, otherURL, otherGroup, sameURLGroup, otherNode]
        for item in items {
            NotificationCenter.default.addObserver(
                item, selector: #selector(MenuItemProbe.updateDelayNotification(note:)),
                name: .speedTestFinishForProxy, object: nil
            )
        }
        defer { items.forEach { NotificationCenter.default.removeObserver($0) } }
        let response = makeResponse()
        let group = response.proxiesMap["selector"]!
        MenuItemProbe.publish(group: group, url: urlA)
        check(target.rawDelay == 150, "matching group, URL and node receive the result")
        check(otherGroup.rawDelay == nil, "same node in another strategy keeps its result")
        check(sameURLGroup.rawDelay == nil, "same URL does not bypass group isolation")
        check(otherURL.rawDelay == nil, "an old URL result cannot overwrite the current URL")
        check(otherNode.rawDelay == nil, "another node does not receive the result")
        MenuItemProbe.publish(group: group, url: urlA, delayStr: "fail", delay: 0)
        check(target.rawDelay == 0 && target.currentDelay == "fail", "matching failure clears prior success")
        let unscoped = Notification(
            name: .speedTestFinishForProxy, object: nil,
            userInfo: ["proxyName": "node", "delay": "300 ms", "rawValue": 300]
        )
        target.updateDelayNotification(note: unscoped)
        check(target.rawDelay == 0, "unscoped notifications cannot overwrite results")
        let defaultURL = MenuItemProbe("selector", url: nil)
        NotificationCenter.default.addObserver(
            defaultURL, selector: #selector(MenuItemProbe.updateDelayNotification(note:)),
            name: .speedTestFinishForProxy, object: nil
        )
        defer { NotificationCenter.default.removeObserver(defaultURL) }
        MenuItemProbe.publish(group: group, url: nil)
        check(defaultURL.rawDelay == 150, "default URL results retain their group context")
        print("\(checks - failures)/\(checks) checks passed")
        if failures > 0 { exit(1) }
    }
}
