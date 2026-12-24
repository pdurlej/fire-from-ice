//
//  MenuBarAllowlistPolicy.swift
//  Ice
//

import Foundation

/// Pure decisions behind the macOS 27 hiding backend.
///
/// macOS 27 can only hide menu bar items through an allowlist of bundle
/// identifiers: every app that isn't listed disappears from the menu bar. This
/// type decides which section an app belongs to and which apps must be listed.
/// It has no system state, so `FireLogic` can test it without a Mac.
enum MenuBarAllowlistPolicy {
    /// The section an app was last seen in. Hiding works per app on macOS 27,
    /// not per item.
    enum Section: String {
        case visible
        case hidden
        case alwaysHidden

        /// Sections further right in the menu bar are more visible.
        fileprivate var visibility: Int {
            switch self {
            case .visible: 2
            case .hidden: 1
            case .alwaysHidden: 0
            }
        }
    }

    /// A menu bar item as reported by its owner over Accessibility.
    struct ObservedItem: Equatable {
        let bundleID: String
        let midX: Double
    }

    /// Every `MBSystemItemIdentifier`: battery, Bluetooth, clock, displays,
    /// keyboard, volume, Wi-Fi, screen mirroring and Control Center.
    static let allSystemItems = Array(0...8)

    /// How long to wait before repeating a configuration that just failed.
    static let failureRetryInterval: TimeInterval = 5

    /// Whether the system would keep Fire's own icon while it hides others.
    ///
    /// macOS 27 matches the allowlist against bundle identifiers only for apps
    /// inside `/Applications`. It knows any other app by its file path, which
    /// no allowlist can name, so hiding a section would hide Fire's icon too
    /// and leave no way to bring the section back.
    static func canKeepOwnIcon(bundlePath: String) -> Bool {
        bundlePath.hasPrefix("/Applications/")
    }

    /// Whether Fire must never hide the app. The nine system items don't cover
    /// everything Apple draws: Spotlight, for example, is `com.apple.campo`.
    static func isAlwaysAllowed(_ bundleID: String, ownBundleID: String) -> Bool {
        bundleID == ownBundleID
            || bundleID.hasPrefix(ownBundleID + ".")
            || bundleID.hasPrefix("com.apple.")
    }

    /// Updates the remembered sections with what is in the menu bar now.
    ///
    /// A known app changes section only after the user dragged an item. While
    /// some items are hidden, macOS keeps saving positions for the others, so
    /// items near a divider can come back on its other side. Following that
    /// would slowly empty the hidden section.
    ///
    /// Apps that weren't observed keep their section, because an app that is
    /// hidden, not running or pushed out by a full menu bar has no position.
    /// Without the hidden divider there is nothing to compare with, so nothing
    /// changes.
    static func updatedSections(
        previous: [String: Section],
        observed: [ObservedItem],
        hiddenDividerX: Double?,
        alwaysHiddenDividerX: Double?,
        afterUserDrag: Bool,
        ownBundleID: String
    ) -> [String: Section] {
        guard let hiddenDividerX else {
            return previous
        }
        var current = [String: Section]()
        for item in observed where !isAlwaysAllowed(item.bundleID, ownBundleID: ownBundleID) {
            let section: Section = if item.midX > hiddenDividerX {
                .visible
            } else if let alwaysHiddenDividerX, item.midX < alwaysHiddenDividerX {
                .alwaysHidden
            } else {
                .hidden
            }
            // An app with items in several sections goes to the most visible
            // one, so Fire never hides an item the user left in the open.
            if let existing = current[item.bundleID], existing.visibility >= section.visibility {
                continue
            }
            current[item.bundleID] = section
        }
        return previous.merging(current) { old, new in afterUserDrag ? new : old }
    }

    /// The apps to conceal for the given section states.
    static func concealedBundleIDs(
        sections: [String: Section],
        isHiddenSectionHidden: Bool,
        isAlwaysHiddenSectionHidden: Bool,
        ownBundleID: String
    ) -> Set<String> {
        let concealed = sections.filter { bundleID, section in
            guard !isAlwaysAllowed(bundleID, ownBundleID: ownBundleID) else {
                return false
            }
            return switch section {
            case .visible: false
            case .hidden: isHiddenSectionHidden
            case .alwaysHidden: isAlwaysHiddenSectionHidden
            }
        }
        return Set(concealed.keys)
    }

    /// The allowlist that conceals exactly the given apps.
    ///
    /// Lists every known app, not only those with a menu bar item, because
    /// some apps don't report their item over Accessibility and would
    /// disappear along with the hidden ones.
    ///
    /// - Returns: `nil` if the known apps are empty. An empty allowlist would
    ///   hide every icon, so the caller must keep what it has.
    static func allowlist(
        knownBundleIDs: Set<String>,
        concealed: Set<String>,
        ownBundleID: String
    ) -> Set<String>? {
        guard !knownBundleIDs.isEmpty else {
            return nil
        }
        return knownBundleIDs.subtracting(concealed).union([ownBundleID])
    }

    /// Whether to activate the desired allowlist now.
    ///
    /// Activating an unchanged allowlist makes the menu bar flash, and
    /// repeating one that just failed would loop.
    static func shouldActivate(
        desired: Set<String>,
        active: Set<String>?,
        lastFailure: (allowlist: Set<String>, date: Date)?,
        now: Date
    ) -> Bool {
        guard desired != active else {
            return false
        }
        if let lastFailure, lastFailure.allowlist == desired {
            return now.timeIntervalSince(lastFailure.date) >= failureRetryInterval
        }
        return true
    }
}
