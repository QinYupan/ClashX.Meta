//
//  ProxyGroupMenu.swift
//  ClashX
//
//  Created by yicheng on 2020/2/22.
//  Copyright © 2020 west2online. All rights reserved.
//
import AppKit

@objc protocol ProxyGroupMenuHighlightDelegate: AnyObject {
    func highlight(item: NSMenuItem?)
}

class ProxyGroupMenu: NSMenu {
    var highlightDelegates = NSHashTable<ProxyGroupMenuHighlightDelegate>.weakObjects()
    private var originalProxyOrder: [String: Int]?

    override init(title: String) {
        super.init(title: title)
        delegate = self
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
    }

    func add(delegate: ProxyGroupMenuHighlightDelegate) {
        highlightDelegates.add(delegate)
    }

    func remove(_ delegate: ProxyGroupMenuHighlightDelegate) {
        highlightDelegates.remove(delegate)
    }
}

extension ProxyGroupMenu: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        sortProxyItems()
    }

    func menuDidClose(_ menu: NSMenu) {
        highlightDelegates.allObjects.forEach { $0.highlight(item: nil) }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        highlightDelegates.allObjects.forEach { $0.highlight(item: item) }
    }

    private func sortProxyItems() {
        let proxyItems = items.compactMap { $0 as? ProxyMenuItem }
        guard proxyItems.count > 1 else { return }

        if originalProxyOrder == nil {
            originalProxyOrder = Dictionary(uniqueKeysWithValues: proxyItems.enumerated().map { ($0.element.proxyName, $0.offset) })
        }
        guard let originalProxyOrder else { return }

        var otherRegionOrder = [String: Int]()
        for item in proxyItems {
            guard let region = Self.region(in: item.proxyName), Self.priority[region] == nil else { continue }
            if otherRegionOrder[region] == nil {
                otherRegionOrder[region] = otherRegionOrder.count
            }
        }

        let sortedItems = proxyItems.sorted { lhs, rhs in
            let lhsKey = Self.sortKey(for: lhs, originalOrder: originalProxyOrder, otherRegionOrder: otherRegionOrder)
            let rhsKey = Self.sortKey(for: rhs, originalOrder: originalProxyOrder, otherRegionOrder: otherRegionOrder)
            return lhsKey < rhsKey
        }
        proxyItems.forEach(removeItem)
        sortedItems.forEach(addItem)
    }

    private static let priority = ["HK": 0, "TW": 1, "JP": 2]

    private static func sortKey(for item: ProxyMenuItem,
                                originalOrder: [String: Int],
                                otherRegionOrder: [String: Int]) -> (Int, Int, Int, Int) {
        let original = originalOrder[item.proxyName] ?? .max
        guard let region = region(in: item.proxyName) else {
            return (item.sortsBeforeRegions ? 0 : 3, 0, 0, original)
        }
        let section = priority[region] == nil ? 2 : 1
        let regionOrder = priority[region] ?? otherRegionOrder[region] ?? .max
        let delay = item.sortDelay.flatMap { $0 > 0 ? $0 : nil } ?? .max
        return (section, regionOrder, delay, original)
    }

    private static func region(in name: String) -> String? {
        let compactName = name.lowercased().filter { $0.isLetter }
        if compactName.contains("香港") || compactName.contains("hongkong") || name.contains("🇭🇰") { return "HK" }
        if compactName.contains("台湾") || compactName.contains("台灣") || compactName.contains("taiwan") || name.contains("🇹🇼") { return "TW" }
        if compactName.contains("日本") || compactName.contains("japan") || name.contains("🇯🇵") { return "JP" }

        let scalars = Array(name.unicodeScalars)
        for index in 0 ..< max(0, scalars.count - 1) {
            let first = scalars[index].value
            let second = scalars[index + 1].value
            if (0x1F1E6 ... 0x1F1FF).contains(first), (0x1F1E6 ... 0x1F1FF).contains(second) {
                return String(String.UnicodeScalarView([scalars[index], scalars[index + 1]]))
            }
        }
        return nil
    }
}
