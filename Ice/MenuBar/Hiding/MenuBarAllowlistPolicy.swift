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
        var visibility: Int {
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

    /// Where Fire's dividers are.
    struct Dividers: Equatable {
        let hidden: Double
        /// `nil` if the always-hidden section is turned off.
        let alwaysHidden: Double?

        func section(at midX: Double) -> Section {
            if midX > hidden {
                return .visible
            }
            if let alwaysHidden, midX < alwaysHidden {
                return .alwaysHidden
            }
            return .hidden
        }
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

    /// Whether the user can choose a section for the app. macOS hides an app
    /// outside `/Applications` whenever it hides anything.
    static func canChooseSection(bundleID: String, bundlePath: String, ownBundleID: String) -> Bool {
        bundlePath.hasPrefix("/Applications/") && !isAlwaysAllowed(bundleID, ownBundleID: ownBundleID)
    }

    /// The app that contains the given bundle, or the bundle itself. Icons
    /// often belong to a helper inside the app the user knows.
    static func applicationPath(containing bundlePath: String) -> String {
        let components = bundlePath.split(separator: "/")
        guard let index = components.firstIndex(where: { $0.hasSuffix(".app") }) else {
            return bundlePath
        }
        return "/" + components[...index].joined(separator: "/")
    }

    /// Adds a section for every app that doesn't have one yet, based on where
    /// its items are.
    ///
    /// Known apps keep theirs. While some items are hidden, macOS keeps saving
    /// positions for the others, so items near a divider can come back on its
    /// other side. Following that would slowly empty the hidden section, and
    /// would undo what the user chose in the settings.
    static func sectionsAddingNewApps(
        to sections: [String: Section],
        observed: [ObservedItem],
        dividers: Dividers,
        ownBundleID: String
    ) -> [String: Section] {
        let new = observedSections(observed, dividers: dividers, ownBundleID: ownBundleID)
        return sections.merging(new) { known, _ in known }
    }

    /// Moves the apps that a dragged divider passed over.
    static func sectionsAfterDividerDrag(
        _ sections: [String: Section],
        observed: [ObservedItem],
        from oldDividers: Dividers,
        to newDividers: Dividers,
        ownBundleID: String
    ) -> [String: Section] {
        let old = observedSections(observed, dividers: oldDividers, ownBundleID: ownBundleID)
        let new = observedSections(observed, dividers: newDividers, ownBundleID: ownBundleID)
        return sections.merging(new.filter { old[$0.key] != $0.value }) { _, moved in moved }
    }

    /// The section for an app after the user dragged one of its items, or `nil`
    /// if the item didn't cross a divider. Reordering items within a section
    /// must not undo what the user chose in the settings.
    static func sectionAfterDrag(from start: Section, itemPositions: [Double], dividers: Dividers) -> Section? {
        let end = itemPositions.map(dividers.section(at:)).max { $0.visibility < $1.visibility }
        return end == start ? nil : end
    }

    /// The section each app is in, judging only by position. An app with items
    /// in several sections counts as in the most visible one, so Fire never
    /// hides an item the user left in the open.
    private static func observedSections(
        _ observed: [ObservedItem],
        dividers: Dividers,
        ownBundleID: String
    ) -> [String: Section] {
        observed
            .filter { !isAlwaysAllowed($0.bundleID, ownBundleID: ownBundleID) }
            .reduce(into: [:]) { result, item in
                let section = dividers.section(at: item.midX)
                if let existing = result[item.bundleID], existing.visibility >= section.visibility {
                    return
                }
                result[item.bundleID] = section
            }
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
