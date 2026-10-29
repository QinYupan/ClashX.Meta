//
//  ClashProxy.swift
//  ClashX
//
//  Created by CYC on 2019/3/17.
//  Copyright © 2019 west2online. All rights reserved.
//

import Cocoa
import SwiftyJSON

enum ClashProxyType: Codable, Equatable {
    
    case urltest
    case fallback
    case loadBalance
    case select
    case relay
    
    case direct
    case reject
    case pass
    
    case proxy(String)
    
    private static let standardTypes: [String: ClashProxyType] = [
        "URLTest": .urltest,
        "Fallback": .fallback,
        "LoadBalance": .loadBalance,
        "Selector": .select,
        "Relay": .relay,
        "Direct": .direct,
        "Reject": .reject,
        "Pass": .pass
    ]
    
    var rawString: String {
        switch self {
        case .proxy(let string):
            return string
        default:
            return ClashProxyType.standardTypes.first {
                $0.value == self
            }?.key ?? "Unknown"
        }
    }

    init(rawString: String) {
        let type = ClashProxyType.standardTypes.first {
            $0.key.caseInsensitiveCompare(rawString) == .orderedSame
        }?.value
        
        if let type {
            self = type
        } else {
            self = .proxy(rawString)
        }
    }
	
	init(from decoder: Decoder) throws {
		let container = try decoder.singleValueContainer()
		let rawString = try container.decode(String.self)
        self = .init(rawString: rawString)
	}
	

    static let proxyGroups: [ClashProxyType] = [.select, .urltest, .fallback, .loadBalance]

    var isAutoGroup: Bool {
        switch self {
        case .urltest, .fallback, .loadBalance:
            return true
        default:
            return false
        }
    }

    static func isProxyGroup(_ proxy: ClashProxy) -> Bool {
        switch proxy.type {
        case .select, .urltest, .fallback, .loadBalance, .relay: return true
        default: return false
        }
    }

    static func isBuiltInProxy(_ proxy: ClashProxy) -> Bool {
        switch proxy.name {
        case "DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE": return true
        default: return false
        }
    }
}

typealias ClashProxyName = String
typealias ClashProviderName = String

struct ProxySwitchEvent {
    let proxyName: ClashProxyName
    let detail: String
}

class ClashProxySpeedHistory: Codable {
    let time: Date
    let delay: Int
    let meanDelay: Int?

    class HisDateFormaterInstance {
        static let shared = HisDateFormaterInstance()
        lazy var formater: DateFormatter = {
            var f = DateFormatter()
            f.dateFormat = "HH:mm"
            return f
        }()
    }

	lazy var delayInt: Int = {
		meanDelay ?? delay
	}()

	lazy var delayDisplay: String = {
		switch delayInt {
		case 0: return NSLocalizedString("fail", comment: "")
		default: return "\(delayInt) ms"
		}
	}()

    lazy var dateDisplay: String = HisDateFormaterInstance.shared.formater.string(from: time)

    lazy var displayString: String = "\(dateDisplay) \(delayDisplay)"
}

private struct ClashProxySpeedTestResult: Codable {
    let alive: Bool?
    let history: [ClashProxySpeedHistory]
}

class ClashProxy: Codable {
	let id: String?
    let name: ClashProxyName
    let type: ClashProxyType
    let all: [ClashProxyName]?
    let history: [ClashProxySpeedHistory]
    private let extra: [String: ClashProxySpeedTestResult]?
    let testUrl: String?
    let expectedStatus: String?
    let now: ClashProxyName?
    let alive: Bool?
    weak var enclosingResp: ClashProxyResp?
    weak var enclosingProvider: ClashProvider?
	
	let hidden: Bool?
	let udp: Bool
	let xudp: Bool
	let tfo: Bool

    enum SpeedtestAbleItem {
        case proxy(name: ClashProxyName)
        case provider(name: ClashProxyName, provider: ClashProviderName)
        case group(name: ClashProxyName)
    }

    private static var nameLengthCachedMap = [ClashProxyName: CGFloat]()
    static func cleanCache() {
        nameLengthCachedMap.removeAll()
    }

    lazy var speedtestAble: [SpeedtestAbleItem] = {
        guard let resp = enclosingResp, let allProxys = all else { return [] }
        var proxys = [SpeedtestAbleItem]()
        for proxy in allProxys {
			if let p = resp.proxiesMap[proxy] {
				if !ClashProxyType.isProxyGroup(p) {
					if let provider = p.enclosingProvider {
						proxys.append(.provider(name: p.name, provider: provider.name))
					} else {
						proxys.append(.proxy(name: p.name))
					}
				} else {
					proxys.append(.group(name: p.name))
				}
			}
        }
        return proxys
    }()

    lazy var isSpeedTestable: Bool = !speedtestAble.isEmpty

    private enum CodingKeys: String, CodingKey {
        case type, all, history, extra, testUrl, expectedStatus, now, name, udp, xudp, tfo, id, alive, hidden
    }

    func history(for testUrl: String?) -> [ClashProxySpeedHistory] {
        guard let testUrl, !testUrl.isEmpty else { return history }
        return extra?[testUrl]?.history ?? []
    }

    func isAlive(for testUrl: String?) -> Bool? {
        guard let testUrl, !testUrl.isEmpty else { return alive }
        return extra?[testUrl]?.alive
    }

    func latestBatchTime(for testUrl: String?) -> Date? {
        all?
            .compactMap({ enclosingResp?.proxiesMap[$0]?.history(for: testUrl).last?.time })
            .max()
    }

    func latestBatchHistory(for proxy: ClashProxy, testUrl: String?) -> ClashProxySpeedHistory? {
        let batchWindow: TimeInterval = 30
        guard let latestTime = latestBatchTime(for: testUrl),
            let history = proxy.history(for: testUrl).last,
            latestTime.timeIntervalSince(history.time) <= batchWindow
        else { return nil }
        return history
    }

    var displayTestUrl: String? {
        if let testUrl, !testUrl.isEmpty { return testUrl }
        return all?
            .compactMap { enclosingResp?.proxiesMap[$0] }
            .first { $0.type.isAutoGroup && !($0.testUrl ?? "").isEmpty }?
            .testUrl
    }

    var displayExpectedStatus: String? {
        if let expectedStatus, !expectedStatus.isEmpty { return expectedStatus }
        guard let url = displayTestUrl else { return nil }
        return all?
            .compactMap { enclosingResp?.proxiesMap[$0] }
            .first { $0.type.isAutoGroup && $0.testUrl == url }?
            .expectedStatus
    }

    lazy var maxProxyNameLength: CGFloat = {
        let rect = CGSize(width: CGFloat.greatestFiniteMagnitude, height: 20)

        let lengths = all?.compactMap { name -> CGFloat in
            if let length = ClashProxy.nameLengthCachedMap[name] {
                return length
            }

            let rects = CGSize(width: CGFloat.greatestFiniteMagnitude, height: 20)
            let attr = [NSAttributedString.Key.font: NSFont.menuBarFont(ofSize: 14)]
            let length = (name as NSString)
                .boundingRect(with: rect,
                              options: .usesLineFragmentOrigin,
                              attributes: attr).width
            ClashProxy.nameLengthCachedMap[name] = length
            return length
        }
        return lengths?.max() ?? 0
    }()
}

class ClashProxyResp {
    var proxies: [ClashProxy]

    var proxiesMap: [ClashProxyName: ClashProxy]

    var enclosingProviderResp: ClashProviderResp?

    init(_ data: Data?) {
        guard let data
        else {
            self.proxiesMap = [:]
            self.proxies = []
            return
        }
        let proxies = JSON(data)["proxies"]
        var proxiesModel = [ClashProxy]()

        var proxiesMap = [ClashProxyName: ClashProxy]()

        let decoder = ApiRequestTransport.makeJSONDecoder()
        for value in proxies.dictionaryValue.values {
            guard let data = try? value.rawData() else {
                continue
            }
            guard let proxy = try? decoder.decode(ClashProxy.self, from: data) else {
                continue
            }
            proxiesModel.append(proxy)
            proxiesMap[proxy.name] = proxy
        }
        self.proxiesMap = proxiesMap
        self.proxies = proxiesModel

        for proxy in self.proxies {
            proxy.enclosingResp = self
        }
    }

    func updateProvider(_ providerResp: ClashProviderResp) {
        enclosingProviderResp = providerResp
        for provider in providerResp.providers.values {
            for proxy in provider.proxies {
                proxy.enclosingResp = self
                proxy.enclosingProvider = provider
                proxiesMap[proxy.name] = proxy
                proxies.append(proxy)
            }
        }
    }

    lazy var proxiesSortMap: [ClashProxyName: Int] = {
        var map = [ClashProxyName: Int]()
        for (idx, proxy) in (self.proxiesMap["GLOBAL"]?.all ?? []).enumerated() {
            map[proxy] = idx
        }
        return map
    }()

    lazy var proxyGroups: [ClashProxy] = proxies.filter {
        ClashProxyType.isProxyGroup($0)
    }.sorted(by: { proxiesSortMap[$0.name] ?? -1 < proxiesSortMap[$1.name] ?? -1 })

    lazy var longestProxyGroupName = proxyGroups.max { $1.name.count > $0.name.count }?.name ?? ""

    lazy var maxProxyNameLength: CGFloat = {
        let rect = CGSize(width: CGFloat.greatestFiniteMagnitude, height: 20)
        let attr = [NSAttributedString.Key.font: NSFont.menuBarFont(ofSize: 0)]
        return (self.longestProxyGroupName as NSString)
            .boundingRect(with: rect,
                          options: .usesLineFragmentOrigin,
                          attributes: attr).width
    }()
}
