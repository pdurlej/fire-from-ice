//
//  AssessmentModeHidingController.swift
//  Ice
//

import Cocoa
import Combine
import OSLog

/// Hides menu bar sections on macOS 27.
///
/// Up to macOS 26 Fire hides a section by making its divider so wide that the
/// items left of it move offscreen. macOS 27 draws the menu bar as one window
/// and ignores that. Here Fire remembers which apps sit left of each divider
/// and, while a section is hidden, holds a system restriction that leaves
/// those apps out of the menu bar.
@MainActor
final class AssessmentModeHidingController {
    /// Whether this backend is in use. Decided once: macOS 27 or later, with
    /// the private framework present and Fire installed where its own icon
    /// survives. Otherwise Fire behaves as before.
    static let isSupported: Bool = {
        guard #available(macOS 27.0, *) else {
            return false
        }
        let logger = Logger(category: "AssessmentModeHiding")
        guard FireAssessmentModeAssertion.isAvailable else {
            logger.error("Not hiding: the private menu bar framework is missing or has changed")
            return false
        }
        guard MenuBarAllowlistPolicy.canKeepOwnIcon(bundlePath: Bundle.main.bundlePath) else {
            logger.error("Not hiding: Fire has to run from /Applications")
            return false
        }
        return true
    }()

    /// Lets the menu bar finish moving items before Fire reads positions.
    private static let settleDelay = Duration.milliseconds(700)

    /// Hiding frees space, which can reveal items that didn't fit before. Those
    /// may need hiding too, so Fire looks again while that finds more. A full
    /// menu bar gives up about two per round.
    private static let maxFollowUpObservations = 20

    private let logger = Logger(category: "AssessmentModeHiding")
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "com.jordanbaird.Ice"

    private weak var appState: AppState?
    private var cancellables = Set<AnyCancellable>()

    private var sections = [String: MenuBarAllowlistPolicy.Section]()

    /// Whether the user dragged an item since the last observation.
    private var hasUserDragged = false

    /// Every app seen since launch. Never shrinks, so apps that come and go
    /// don't change the allowlist and make the menu bar flash.
    private var knownBundleIDs = Set<String>()

    private var assertion: FireAssessmentModeAssertion?
    private var activeAllowlist: Set<String>?
    private var concealed = Set<String>()

    private var pending: (assertion: FireAssessmentModeAssertion, allowlist: Set<String>)?
    private var lastFailure: (allowlist: Set<String>, date: Date)?
    private var retryTask: Task<Void, Never>?
    private var observationTask: Task<Void, Never>?

    /// The process that enforces the restriction. If it restarts, the
    /// restriction is gone.
    private var menuBarAgentPID: pid_t?

    func performSetup(with appState: AppState) {
        self.appState = appState
        let stored = Defaults.dictionary(forKey: .assessmentModeSections) as? [String: String] ?? [:]
        sections = stored.compactMapValues(MenuBarAllowlistPolicy.Section.init)

        var c = Set<AnyCancellable>()

        // `$state` publishes before the value changes; the hop to the main
        // queue makes `update()` read the new one.
        Publishers.MergeMany(appState.menuBarManager.sections.map { $0.controlItem.$state.removeDuplicates() })
            .debounce(for: .milliseconds(20), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.update()
                self?.scheduleObservation()
            }
            .store(in: &c)

        // Unlike the launch notification, this includes menu bar-only apps.
        NSWorkspace.shared.publisher(for: \.runningApplications)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] apps in
                self?.runningApplicationsChanged(apps)
            }
            .store(in: &c)

        appState.$isDraggingMenuBarItem
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.hasUserDragged = true
                self?.scheduleObservation()
            }
            .store(in: &c)

        appState.settings.advanced.$enableAlwaysHiddenSection
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.update()
                self?.scheduleObservation()
            }
            .store(in: &c)

        cancellables = c
        logger.notice("Using the macOS 27 hiding backend")
    }

    // MARK: Observing

    private func runningApplicationsChanged(_ apps: [NSRunningApplication]) {
        let agentPID = apps.first { $0.bundleIdentifier == "com.apple.MenuBarAgent" }?.processIdentifier
        let agentRestarted = agentPID != nil && menuBarAgentPID != nil && agentPID != menuBarAgentPID
        if agentRestarted {
            logger.notice("MenuBarAgent restarted, restoring the restriction")
            dropAssertion()
        }
        menuBarAgentPID = agentPID ?? menuBarAgentPID

        let bundleIDs = Set(apps.compactMap(\.bundleIdentifier))
        guard agentRestarted || !bundleIDs.isSubset(of: knownBundleIDs) else {
            return
        }
        knownBundleIDs.formUnion(bundleIDs)
        update()
        scheduleObservation()
    }

    private func scheduleObservation(followUp: Int = 0) {
        observationTask?.cancel()
        observationTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else {
                return
            }
            await self?.observe(followUp: followUp)
        }
    }

    private func observe(followUp: Int) async {
        // Items move while the user drags one or a new restriction settles.
        guard let appState, !appState.isDraggingMenuBarItem, pending == nil else {
            return
        }
        let concealedBefore = concealed
        let items = await MenuBarItemObserver.observe(excluding: ProcessInfo.processInfo.processIdentifier)
        guard !Task.isCancelled, concealed == concealedBefore, pending == nil else {
            return
        }

        let updated = MenuBarAllowlistPolicy.updatedSections(
            previous: sections,
            // A concealed app has no real position.
            observed: items.filter { !concealed.contains($0.bundleID) },
            hiddenDividerX: dividerX(for: .hidden),
            alwaysHiddenDividerX: dividerX(for: .alwaysHidden),
            afterUserDrag: hasUserDragged,
            ownBundleID: ownBundleID
        )
        hasUserDragged = false
        logger.debug("Observed \(items.count) items, hidden divider at \(self.dividerX(for: .hidden) ?? -1)")
        guard updated != sections else {
            return
        }
        sections = updated
        Defaults.set(updated.mapValues(\.rawValue), forKey: .assessmentModeSections)
        update()
        if concealed != concealedBefore, followUp < Self.maxFollowUpObservations {
            scheduleObservation(followUp: followUp + 1)
        }
    }

    private func dividerX(for name: MenuBarSection.Name) -> Double? {
        guard
            let section = appState?.menuBarManager.section(withName: name),
            section.isEnabled,
            let frame = section.controlItem.window?.frame
        else {
            return nil
        }
        return frame.midX
    }

    // MARK: Hiding

    /// Makes the restriction match the current section states.
    private func update() {
        guard let menuBarManager = appState?.menuBarManager else {
            return
        }
        func isHidden(_ name: MenuBarSection.Name) -> Bool {
            menuBarManager.controlItem(withName: name)?.state == .hideSection
        }
        let isAlwaysHiddenEnabled = menuBarManager.section(withName: .alwaysHidden)?.isEnabled ?? false
        let concealed = MenuBarAllowlistPolicy.concealedBundleIDs(
            sections: sections,
            isHiddenSectionHidden: isHidden(.hidden),
            // Without its divider, the section is part of the hidden one.
            isAlwaysHiddenSectionHidden: isHidden(isAlwaysHiddenEnabled ? .alwaysHidden : .hidden),
            ownBundleID: ownBundleID
        )

        guard !concealed.isEmpty else {
            self.concealed = []
            dropAssertion()
            return
        }
        guard let allowlist = MenuBarAllowlistPolicy.allowlist(
            knownBundleIDs: knownBundleIDs,
            concealed: concealed,
            ownBundleID: ownBundleID
        ) else {
            return
        }
        self.concealed = concealed
        activate(allowlist)
    }

    private func activate(_ allowlist: Set<String>) {
        guard pending?.allowlist != allowlist else {
            return
        }
        guard MenuBarAllowlistPolicy.shouldActivate(
            desired: allowlist,
            active: pending == nil ? activeAllowlist : nil,
            lastFailure: lastFailure,
            now: .now
        ) else {
            return
        }

        // The old restriction stays until the new one is in place, so the
        // hidden icons don't flash in between.
        pending?.assertion.invalidate()
        let new = FireAssessmentModeAssertion()
        pending = (new, allowlist)
        new.activate(
            withAllowedSystemItems: MenuBarAllowlistPolicy.allSystemItems.map { NSNumber(value: $0) },
            allowedBundleIdentifiers: allowlist.sorted()
        ) { [weak self] error in
            self?.activationFinished(new, allowlist: allowlist, error: error)
        }
    }

    private func activationFinished(_ new: FireAssessmentModeAssertion, allowlist: Set<String>, error: Error?) {
        guard pending?.assertion === new else {
            // Replaced or dropped in the meantime.
            new.invalidate()
            return
        }
        pending = nil
        if let error {
            logger.error("Hiding failed: \(error, privacy: .public)")
            new.invalidate()
            lastFailure = (allowlist, .now)
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(MenuBarAllowlistPolicy.failureRetryInterval))
                if !Task.isCancelled {
                    self?.update()
                }
            }
            return
        }
        lastFailure = nil
        assertion?.invalidate()
        assertion = new
        activeAllowlist = allowlist
        logger.debug("Hiding \(self.concealed.count) apps, allowing \(allowlist.count)")
    }

    private func dropAssertion() {
        retryTask?.cancel()
        pending?.assertion.invalidate()
        pending = nil
        if assertion != nil {
            logger.debug("Showing every app")
        }
        assertion?.invalidate()
        assertion = nil
        activeAllowlist = nil
    }
}
