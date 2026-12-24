//
//  MenuBarItemObserver.swift
//  Ice
//

import Cocoa

/// Finds menu bar items on macOS 27, where they no longer have windows, by
/// asking every app for its `AXExtrasMenuBar`.
enum MenuBarItemObserver {
    /// How long one Accessibility call may wait for an app.
    private static let messagingTimeout: Float = 0.5

    /// A hit test blocks the main thread. The first one in a process takes
    /// about 150 ms, later ones at most 40 ms.
    private static let hitTestTimeout: Float = 0.25

    /// Blocks on other processes, so it needs threads of its own.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "MenuBarItemObserver"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 12
        return queue
    }()

    /// Returns the items of all running apps except the given one. Apps that
    /// don't answer in time are left out.
    static func observe(excluding ownPID: pid_t) async -> [MenuBarAllowlistPolicy.ObservedItem] {
        // Apps that can't have a user interface can't have an item either.
        // Skipping them avoids dozens of web content processes that time out.
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy != .prohibited && $0.processIdentifier != ownPID && !$0.isTerminated
        }
        return await withTaskGroup(of: [MenuBarAllowlistPolicy.ObservedItem].self) { group in
            for app in apps {
                guard let bundleID = app.bundleIdentifier else {
                    continue
                }
                let pid = app.processIdentifier
                group.addTask {
                    await positions(pid: pid).map {
                        MenuBarAllowlistPolicy.ObservedItem(bundleID: bundleID, midX: $0)
                    }
                }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
    }

    /// Returns the horizontal centers of one app's items.
    static func positions(pid: pid_t) async -> [Double] {
        await withCheckedContinuation { continuation in
            queue.addOperation {
                continuation.resume(returning: itemPositions(pid: pid))
            }
        }
    }

    private static func itemPositions(pid: pid_t) -> [Double] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        guard
            let menuBar = copyAttribute("AXExtrasMenuBar", of: app),
            CFGetTypeID(menuBar) == AXUIElementGetTypeID()
        else {
            return []
        }
        // The type ID check above makes this cast safe.
        let children = copyAttribute(kAXChildrenAttribute, of: unsafeDowncast(menuBar, to: AXUIElement.self))
        return (children as? [AXUIElement] ?? []).compactMap { item in
            AXUIElementSetMessagingTimeout(item, messagingTimeout)
            guard
                let position = position(of: item),
                let size = size(of: item),
                size.width > 0
            else {
                return nil
            }
            return position.x + size.width / 2
        }
    }

    private static func copyAttribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func copyAXValue(_ name: String, of element: AXUIElement) -> AXValue? {
        guard
            let value = copyAttribute(name, of: element),
            CFGetTypeID(value) == AXValueGetTypeID()
        else {
            return nil
        }
        return unsafeDowncast(value, to: AXValue.self)
    }

    private static func position(of element: AXUIElement) -> CGPoint? {
        var point = CGPoint.zero
        guard let value = copyAXValue(kAXPositionAttribute, of: element), AXValueGetValue(value, .cgPoint, &point) else {
            return nil
        }
        return point
    }

    private static func size(of element: AXUIElement) -> CGSize? {
        var size = CGSize.zero
        guard let value = copyAXValue(kAXSizeAttribute, of: element), AXValueGetValue(value, .cgSize, &size) else {
            return nil
        }
        return size
    }

    // MARK: Hit Testing

    private enum HitTestResult {
        case item(AXUIElement)
        case nothing
        /// An app is there but didn't answer, or doesn't describe its item.
        case unknown
    }

    /// Whether another app's menu bar item is at the given point, in Core
    /// Graphics coordinates. Also `true` if that can't be determined, so that
    /// Fire leaves the click alone.
    static func isItem(at point: CGPoint) -> Bool {
        if case .nothing = hitTest(point) {
            return false
        }
        return true
    }

    /// The process that owns the menu bar item at the given point, in Core
    /// Graphics coordinates.
    static func ownerPID(at point: CGPoint) -> pid_t? {
        guard case .item(let element) = hitTest(point) else {
            return nil
        }
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    /// Asks the system every time. Items move in response to the same events
    /// this answers questions about, so a cached frame would be stale.
    ///
    /// Don't call this for a point on Fire's own items: the answer would have
    /// to come from this process, which is waiting for it.
    private static func hitTest(_ point: CGPoint) -> HitTestResult {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, hitTestTimeout)
        var element: AXUIElement?
        switch AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element) {
        case .success:
            guard let element, copyAttribute(kAXSubroleAttribute, of: element) as? String == "AXMenuExtra" else {
                return .nothing
            }
            return .item(element)
        case .noValue:
            return .nothing
        default:
            return .unknown
        }
    }
}
