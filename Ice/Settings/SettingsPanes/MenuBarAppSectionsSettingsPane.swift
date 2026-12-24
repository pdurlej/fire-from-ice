//
//  MenuBarAppSectionsSettingsPane.swift
//  Ice
//

import SwiftUI

/// The Layout pane on macOS 27: a list of apps with a section for each.
///
/// macOS 27 hides icons per app, and on a full menu bar the dividers aren't
/// reachable, so dragging icons isn't enough there.
struct MenuBarAppSectionsSettingsPane: View {
    /// An app as the user knows it, with the helpers inside it.
    private struct AppEntry: Identifiable {
        let path: String
        let name: String
        let icon: NSImage
        let bundleIDs: Set<String>

        var id: String { path }
    }

    @ObservedObject var controller: AssessmentModeHidingController
    @ObservedObject var advancedSettings: AdvancedSettings

    /// Apps Fire has seen in the menu bar.
    @State private var menuBarApps = [AppEntry]()

    /// Running apps whose icon Fire can't see, if they have one.
    @State private var otherApps = [AppEntry]()

    @State private var isShowingOtherApps = false

    var body: some View {
        IceForm(spacing: 20) {
            header
            menuBarAppsSection
            otherAppsSection
        }
        .onAppear {
            updateApps(sections: controller.sections)
            controller.scheduleObservation()
        }
        .onReceive(controller.$sections) { sections in
            updateApps(sections: sections)
        }
        .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications).receive(on: DispatchQueue.main)) { _ in
            updateApps(sections: controller.sections)
        }
    }

    private var header: some View {
        IceSection {
            VStack(spacing: 3) {
                Text("Choose which apps to hide from the menu bar.")
                    .font(.title3.bold())
                Text("All icons of an app are hidden together. Apps outside the Applications folder always hide with them.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(15)
        }
    }

    @ViewBuilder
    private var menuBarAppsSection: some View {
        if menuBarApps.isEmpty {
            Text("Looking for menu bar apps…")
                .foregroundStyle(.secondary)
        } else {
            IceSection {
                ForEach(menuBarApps, content: row)
            }
        }
    }

    @ViewBuilder
    private var otherAppsSection: some View {
        if !otherApps.isEmpty {
            DisclosureGroup("Other running apps", isExpanded: $isShowingOtherApps) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("These apps may have an icon that doesn't fit in the menu bar right now.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    IceSection {
                        ForEach(otherApps, content: row)
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private func row(for app: AppEntry) -> some View {
        IcePicker(selection: section(for: app)) {
            ForEach(availableSections, id: \.self) { section in
                Text(section.name.localized).tag(section)
            }
        } label: {
            HStack(spacing: 8) {
                Image(nsImage: app.icon)
                    .resizable()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text(verbatim: app.name)
                    .lineLimit(1)
            }
        }
    }

    private var availableSections: [MenuBarAllowlistPolicy.Section] {
        advancedSettings.enableAlwaysHiddenSection ? [.visible, .hidden, .alwaysHidden] : [.visible, .hidden]
    }

    private func section(for app: AppEntry) -> Binding<MenuBarAllowlistPolicy.Section> {
        Binding {
            let section = app.bundleIDs.compactMap { controller.sections[$0] }
                .max { $0.visibility < $1.visibility } ?? .visible
            // Without an always-hidden section, its apps are in the hidden one.
            return availableSections.contains(section) ? section : .hidden
        } set: { section in
            controller.setSection(section, for: app.bundleIDs)
        }
    }

    private func updateApps(sections: [String: MenuBarAllowlistPolicy.Section]) {
        let entries = appEntries(knownBundleIDs: Set(sections.keys))
        menuBarApps = entries.filter { !$0.bundleIDs.isDisjoint(with: sections.keys) }
        otherApps = entries.filter { $0.bundleIDs.isDisjoint(with: sections.keys) }
    }

    /// Running apps and apps Fire knows. Leaves out apps that are no longer
    /// installed or can't be hidden on their own.
    private func appEntries(knownBundleIDs: Set<String>) -> [AppEntry] {
        var paths = [String: String]()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
            if let bundleID = app.bundleIdentifier, let url = app.bundleURL {
                paths[bundleID] = url.path
            }
        }
        for bundleID in knownBundleIDs where paths[bundleID] == nil {
            paths[bundleID] = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        }
        let choosable = paths.filter { bundleID, path in
            MenuBarAllowlistPolicy.canChooseSection(
                bundleID: bundleID,
                bundlePath: path,
                ownBundleID: Bundle.main.bundleIdentifier ?? ""
            )
        }
        return Dictionary(grouping: choosable.keys) { bundleID in
            MenuBarAllowlistPolicy.applicationPath(containing: choosable[bundleID] ?? "")
        }
        .map { path, bundleIDs in
            AppEntry(
                path: path,
                name: FileManager.default.displayName(atPath: path).replacing(/\.app$/, with: ""),
                icon: NSWorkspace.shared.icon(forFile: path),
                bundleIDs: Set(bundleIDs)
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private extension MenuBarAllowlistPolicy.Section {
    var name: MenuBarSection.Name {
        switch self {
        case .visible: .visible
        case .hidden: .hidden
        case .alwaysHidden: .alwaysHidden
        }
    }
}
