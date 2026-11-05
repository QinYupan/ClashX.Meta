//
//  ProxyMenuItem.swift
//  ClashX
//
//  Created by CYC on 2019/2/18.
//  Copyright © 2019 west2online. All rights reserved.
//

import Cocoa

class ProxyMenuItem: NSMenuItem {
    let proxyName: String
    let maxProxyNameLength: CGFloat
    private let groupName: String
    private let testUrl: String?
    private let simpleItem: Bool
    private var currentDelay: String?
    private(set) var sortDelay: Int?
    private(set) var sortsBeforeRegions: Bool
    private var switchDetail: String?

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var enableShowUsingView: Bool {
        MenuItemFactory.useViewToRenderProxy
    }

    init(proxy: ClashProxy,
         group: ClashProxy,
         action selector: Selector?,
         simpleItem: Bool = false) {
        proxyName = proxy.name
        let isBuiltInProxy = ClashProxyType.isBuiltInProxy(proxy)
        sortsBeforeRegions = isBuiltInProxy || ClashProxyType.isProxyGroup(proxy)
        groupName = group.name
        testUrl = group.displayTestUrl
        self.simpleItem = simpleItem
        let history = group.latestBatchHistory(for: proxy, testUrl: testUrl)
        currentDelay = history?.delayDisplay
        sortDelay = history?.delayInt
        let switchEvent = MenuItemFactory.latestSwitchEvent(for: group.name)
        switchDetail = switchEvent?.proxyName == proxy.name ? switchEvent?.detail : nil

        maxProxyNameLength = simpleItem ? 0 : group.maxProxyNameLength

        super.init(title: proxyName, action: selector, keyEquivalent: "")

        if (!simpleItem && enableShowUsingView && group.isSpeedTestable) || isBuiltInProxy {
            view = ProxyItemView(proxy: proxy, history: history, switchDetail: switchDetail)
        } else if !simpleItem {
            attributedTitle = getAttributedTitle(name: markedProxyName, delay: currentDelay)
        } else {
            title = markedProxyName
        }
        toolTip = switchDetail
        let selected = group.now == proxy.name
        updateSelected(selected)

        NotificationCenter.default.addObserver(self, selector: #selector(proxyGroupInfoUpdate(note:)), name: .proxyUpdate(for: group.name), object: nil)

        if !simpleItem && !isBuiltInProxy {
            NotificationCenter.default.addObserver(self, selector: #selector(updateDelayNotification(note:)), name: .speedTestFinishForProxy, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(proxyInfoUpdate(note:)), name: .proxyUpdate(for: proxy.name), object: nil)
        }
    }

    @available(*, unavailable)
    required init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func didClick() {
        if let action = action {
            _ = target?.perform(action, with: self)
        }
        menu?.cancelTracking()
    }

    @objc private func updateDelayNotification(note: Notification) {
        guard let name = note.userInfo?["proxyName"] as? String, name == proxyName,
              let sourceGroup = note.userInfo?["groupName"] as? String, sourceGroup == groupName,
              let sourceUrl = note.userInfo?["testUrl"] as? String, sourceUrl == (testUrl ?? "") else {
            return
        }
        if let delay = note.userInfo?["delay"] as? String {
            updateDelay(delay, rawValue: note.userInfo?["rawValue"] as? Int)
        }
    }

    @objc private func proxyInfoUpdate(note: Notification) {
        guard let info = note.object as? ClashProxy else {
            assertionFailure()
            return
        }
        guard let group = info.enclosingResp?.proxiesMap[groupName],
              let history = group.latestBatchHistory(for: info, testUrl: testUrl)
        else {
            updateDelay(nil, rawValue: nil)
            return
        }
        if info.isAlive(for: testUrl) == false {
            updateDelay(NSLocalizedString("fail", comment: ""), rawValue: 0)
        } else {
            updateDelay(history.delayDisplay, rawValue: history.delayInt)
        }
    }

    @objc private func proxyGroupInfoUpdate(note: Notification) {
        guard let group = note.object as? ClashProxy else { return }
        guard ClashProxyType.isProxyGroup(group) else { return }
        let selected = group.now == proxyName
        updateSelected(selected)
        updateSwitchMarker(MenuItemFactory.latestSwitchEvent(for: group.name))
    }

    private func updateSelected(_ selected: Bool) {
        if let v = view as? ProxyItemView {
            v.update(selected: selected)
        } else {
            state = selected ? .on : .off
        }
    }

    private func updateDelay(_ delay: String?, rawValue: Int?) {
        currentDelay = delay
        sortDelay = rawValue
        if enableShowUsingView {
            (view as? ProxyItemView)?.update(str: delay, value: rawValue)
        } else if simpleItem {
            title = markedProxyName
        } else {
            attributedTitle = getAttributedTitle(name: markedProxyName, delay: delay)
        }
    }

    private var markedProxyName: String {
        switchDetail == nil ? proxyName : "\(proxyName)  ↻"
    }

    private func updateSwitchMarker(_ event: ProxySwitchEvent?) {
        switchDetail = event?.proxyName == proxyName ? event?.detail : nil
        toolTip = switchDetail
        if let view = view as? ProxyItemView {
            view.updateSwitchMarker(detail: switchDetail)
        } else if simpleItem {
            title = markedProxyName
        } else {
            attributedTitle = getAttributedTitle(name: markedProxyName, delay: currentDelay)
        }
    }
}

extension ProxyMenuItem: ProxyGroupMenuHighlightDelegate {
    func highlight(item: NSMenuItem?) {
        (view as? ProxyItemView)?.isHighlighted = item == self
    }
}

extension ProxyMenuItem {
    func getAttributedTitle(name: String, delay: String?) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [
            NSTextTab(textAlignment: .right, location: 65 + maxProxyNameLength, options: [:])
        ]
        let proxyName = name.replacingOccurrences(of: "\t", with: " ")
        let str: String
        if let delay = delay {
            str = "\(proxyName)\t\(delay)"
        } else {
            str = proxyName.appending(" ")
        }

        let attributed = NSMutableAttributedString(
            string: str,
            attributes: [
                NSAttributedString.Key.paragraphStyle: paragraph,
                NSAttributedString.Key.font: NSFont.menuBarFont(ofSize: 14)
            ]
        )

        let hackAttr = [NSAttributedString.Key.font: NSFont.menuBarFont(ofSize: 15)]
        attributed.addAttributes(hackAttr, range: NSRange(name.utf16.count ..< name.utf16.count + 1))

        if delay != nil {
            let delayAttr = [NSAttributedString.Key.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)]
            attributed.addAttributes(delayAttr, range: NSRange(name.utf16.count + 1 ..< str.utf16.count))
        }
        return attributed
    }
}
