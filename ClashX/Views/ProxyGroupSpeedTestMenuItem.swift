//
//  ProxyGroupSpeedTestMenuItem.swift
//  ClashX
//
//  Created by yicheng on 2019/10/15.
//  Copyright © 2019 west2online. All rights reserved.
//

import Carbon
import Cocoa

class ProxyGroupSpeedTestMenuItem: NSMenuItem {
    let proxyGroup: ClashProxy
    let testType: TestType

    init(group: ClashProxy) {
        proxyGroup = group
        if group.type.isAutoGroup {
            testType = .reTest
        } else if group.type == .select {
            testType = .benchmark
        } else {
            testType = .unknown
        }

        super.init(title: NSLocalizedString("Benchmark", comment: ""), action: nil, keyEquivalent: "")
        target = self
        action = #selector(healthCheck)

        switch testType {
        case .benchmark:
            view = ProxyGroupSpeedTestMenuItemView(testType.title, time: group.latestBatchTime(for: group.displayTestUrl))
            NotificationCenter.default.addObserver(self,
                                                   selector: #selector(proxyGroupInfoUpdate(note:)),
                                                   name: .proxyUpdate(for: group.name),
                                                   object: nil)
        case .reTest:
            title = testType.title
        case .unknown:
            assertionFailure()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc func healthCheck() {
        guard testType == .reTest else { return }
		Task {
			let benchmark = await currentBenchmark()
            _ = await ProxyHealthCheckManager.shared.getGroupDelay(groupName: benchmark.group.name,
                                                                   url: benchmark.url,
                                                                   expectedStatus: benchmark.expectedStatus)
		}
        menu?.cancelTracking()
    }

    func currentBenchmark() async -> (group: ClashProxy, url: String?, expectedStatus: String?) {
        let response = await ApiRequest.getMergedProxyData()
        return withExtendedLifetime(response) {
            let group = response.proxiesMap[proxyGroup.name] ?? proxyGroup
            return (group, group.displayTestUrl, group.displayExpectedStatus)
        }
    }

    @objc private func proxyGroupInfoUpdate(note: Notification) {
        guard let group = note.object as? ClashProxy else { return }
        (view as? ProxyGroupSpeedTestMenuItemView)?.update(time: group.latestBatchTime(for: group.displayTestUrl))
    }
}

extension ProxyGroupSpeedTestMenuItem: ProxyGroupMenuHighlightDelegate {
    func highlight(item: NSMenuItem?) {
        (view as? ProxyGroupSpeedTestMenuItemView)?.isHighlighted = item == self
    }
}

private class ProxyGroupSpeedTestMenuItemView: MenuItemBaseView {
    private let label: NSTextField
    private let timeLabel: NSTextField

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init(_ title: String, time: Date?) {
        label = VibrancyTextField(labelWithString: title)
        timeLabel = NSTextField(labelWithString: "")
        label.font = type(of: self).labelFont
        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.sizeToFit()
        let rect = NSRect(x: 0, y: 0, width: label.bounds.width + 120, height: 20)
        super.init(frame: rect, autolayout: false)
        addSubview(label)
        addSubview(timeLabel)
        label.textColor = NSColor.labelColor
        timeLabel.textColor = NSColor.secondaryLabelColor
        update(time: time)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var cells: [NSCell?] {
        return [label.cell, timeLabel.cell]
    }

    override var labels: [NSTextField] {
        return [label]
    }

    override func layout() {
        super.layout()
        label.frame = NSRect(x: 20, y: 0, width: label.bounds.width, height: 20)
        timeLabel.sizeToFit()
        timeLabel.frame.origin = NSPoint(x: bounds.width - timeLabel.bounds.width - 20,
                                         y: (bounds.height - timeLabel.bounds.height) / 2)
    }

    func update(time: Date?) {
        timeLabel.stringValue = time.map(Self.timeFormatter.string(from:)) ?? ""
        needsLayout = true
    }

    override func didClickView() {
        Task { [weak self] in
            await self?.startBenchmark()
        }
    }

    @MainActor
    private func startBenchmark() async {
        guard let menuItem = enclosingMenuItem as? ProxyGroupSpeedTestMenuItem else { return }
        let benchmark = await menuItem.currentBenchmark()
        let group = benchmark.group

        label.stringValue = NSLocalizedString("Testing", comment: "")
        enclosingMenuItem?.isEnabled = false
        setNeedsDisplay()

        let delays = await ProxyHealthCheckManager.shared.getGroupDelay(groupName: group.name,
                                                                        url: benchmark.url,
                                                                        expectedStatus: benchmark.expectedStatus)
        guard let menu = enclosingMenuItem else { return }

        group.all?.forEach { proxyName in
            var delayStr = NSLocalizedString("fail", comment: "")
            var delay = 0
            if let d = delays[proxyName], d != 0 {
                delayStr = "\(d) ms"
                delay = d
            }

            NotificationCenter.default.post(
                name: .speedTestFinishForProxy,
                object: nil,
                userInfo: ["proxyName": proxyName,
                           "groupName": group.name,
                           "testUrl": benchmark.url ?? "",
                           "delay": delayStr,
                           "rawValue": delay])
        }

        label.stringValue = menu.title
        update(time: Date())
        menu.isEnabled = true
        setNeedsDisplay()
    }
}

extension ProxyGroupSpeedTestMenuItem {
    enum TestType {
        case benchmark
        case reTest
        case unknown

        var title: String {
            switch self {
            case .benchmark: return NSLocalizedString("Benchmark", comment: "")
            case .reTest: return NSLocalizedString("ReTest", comment: "")
            case .unknown: return ""
            }
        }
    }
}
