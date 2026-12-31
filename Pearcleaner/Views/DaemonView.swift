// Modified for the personal Pear Review build on 2026-12-29.
//
//  DaemonView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 8/10/25.
//

import SwiftUI
import AlinFoundation

struct LaunchItem: Identifiable, Hashable, Equatable {
    let id = UUID()
    let label: String
    let path: String
    let domain: String // user, system, gui, etc.
    let status: String // loaded, unloaded, error
    let pid: String?
    let type: LaunchItemType
    let bundlePath: String?
    let embeddedPlistPaths: [String] // Additional embedded plist locations
    
    enum LaunchItemType: String, CaseIterable {
        case agent = "Launch Agent"
        case daemon = "Launch Daemon"
        case service = "XPC Service"
        
        var systemImage: String {
            switch self {
            case .agent: return "person.circle"
            case .daemon: return "gear.circle"
            case .service: return "network.circle"
            }
        }
    }
}

struct DaemonView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme
    @State private var launchItems: [LaunchItem] = []
    @State private var isLoading: Bool = false
    @State private var lastRefreshDate: Date?
    @State private var selectedFilter: LaunchItemFilter = .all
    @State private var searchText: String = ""
    @State private var selectedService: LaunchItem.ID?
    @State private var sortOrder: [KeyPathComparator<LaunchItem>] = [.init(\.label)]
    @FocusState private var tableFocused: Bool
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    
    enum LaunchItemFilter: String, CaseIterable {
        case all = "All"
        case loaded = "Loaded"
        case unloaded = "Unloaded"
        case running = "Running"
        case agents = "Launch Agents"
        case daemons = "Launch Daemons"
        case services = "XPC Services"
        
        var systemImage: String {
            switch self {
            case .all: return "list.bullet"
            case .loaded: return "checkmark.circle"
            case .unloaded: return "xmark.circle"
            case .running: return "play.circle"
            case .agents: return "person.circle"
            case .daemons: return "gear.circle"
            case .services: return "network"
            }
        }
    }
    
    private var filteredItems: [LaunchItem] {
        var items = launchItems.filter { !$0.label.hasPrefix("com.apple.") }

        // Apply search filter
        if !searchText.isEmpty {
            items = items.filter { item in
                item.label.localizedCaseInsensitiveContains(searchText) ||
                item.path.localizedCaseInsensitiveContains(searchText) ||
                (item.bundlePath?.localizedCaseInsensitiveContains(searchText) ?? false) ||
                item.embeddedPlistPaths.contains { $0.localizedCaseInsensitiveContains(searchText) }
            }
        }
        
        // Apply type/status filter
        switch selectedFilter {
        case .all:
            return items
        case .loaded:
            return items.filter(\.isLoaded)
        case .unloaded:
            return items.filter { !$0.isLoaded }
        case .running:
            return items.filter(\.isRunning)
        case .agents:
            return items.filter { $0.type == .agent }
        case .daemons:
            return items.filter { $0.type == .daemon }
        case .services:
            return items.filter { $0.type == .service }
        }
    }
    
    var body: some View {
        let visible = filteredItems.sorted(using: sortOrder)
        VStack(alignment: .leading, spacing: 0) {
            UtilityListHeader(search: $searchText, lastRefresh: lastRefreshDate, submit: {
                guard !isLoading, let first = visible.first else { return }
                selectedService = first.id
                tableFocused = true
            }) {
                if !isLoading && !visible.isEmpty {
                    Text(visible.count == 1 ? LocalizedStringKey("1 service") : "\(visible.count) services")
                    if selectedFilter == .all {
                        let loaded = visible.lazy.filter(\.isLoaded).count
                        Text("\(loaded) loaded")
                        Text("\(visible.count - loaded) not loaded")
                    }
                }
            }
            if isLoading {
                ProgressView("Loading launch services...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                if selectedFilter != .all || !searchText.isEmpty {
                    UtilityListEmptyState(message: "No items match the current filters", icon: "magnifyingglass",
                                          action: selectedFilter == .all ? "Clear Search" : "Clear Filters") {
                        searchText = ""
                        selectedFilter = .all
                    }
                } else {
                    UtilityListEmptyState(message: "No launch services found", icon: "gearshape.2",
                                          action: "Refresh", perform: refreshLaunchItems)
                }
            } else {
                serviceTable(visible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
        .onAppear {
            if launchItems.isEmpty {
                refreshLaunchItems()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("DaemonViewShouldRefresh"))) { _ in
            refreshLaunchItems()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Filter", selection: $selectedFilter) {
                        ForEach(LaunchItemFilter.allCases, id: \.self) { filter in
                            Label(LocalizedStringKey(filter.rawValue), systemImage: filter.systemImage).tag(filter)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(LocalizedStringKey(selectedFilter.rawValue), systemImage: selectedFilter.systemImage)
                }
                .labelStyle(.titleAndIcon)
                .help("Filter")

                Button {
                    refreshLaunchItems()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(isLoading)
            }
            WindowPanels()
        }
    }

    private func serviceTable(_ visible: [LaunchItem]) -> some View {
        GeometryReader { geometry in
            // Table adds intercolumn spacing, edge insets and a potential scroll bar
            // beyond the specified column widths. Measure the table, not the screen.
            serviceRows(visible, compact: geometry.size.width < 1024)
        }
    }

    private func serviceRows(_ visible: [LaunchItem], compact: Bool) -> some View {
        Table(visible, selection: $selectedService, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.label) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.type.systemImage)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    Text(verbatim: item.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(verbatim: item.label))
                }
            }
            .width(min: 150, ideal: 205)

            TableColumn("Type", value: \.typeTitle) { item in
                Text(item.typeTitle).lineLimit(1).help(item.typeTitle)
            }
            .width(min: 88, ideal: 106, max: 220)

            TableColumn("Status", value: \.statusTitle) { item in
                HStack(spacing: 5) {
                    Image(systemName: item.statusSymbol)
                        .foregroundStyle(item.statusColor)
                        .accessibilityHidden(true)
                    Text(item.statusTitle).lineLimit(1)
                }
                .help(item.statusTitle)
            }
            .width(min: 90, ideal: 108, max: 200)

            TableColumn("PID", value: \.processNumber) { item in
                Text(verbatim: item.processNumber > 0 ? String(item.processNumber) : "—")
                    .monospacedDigit()
            }
            .width(min: 50, ideal: 55, max: 100)

            TableColumn("Location", value: \.path) { item in
                ServiceLocation(item: item)
            }
            .width(min: 90, ideal: 150)

            TableColumn("Actions") { item in
                ServiceActions(item: item, compact: compact, onUpdate: refreshLaunchItems).id(item.id)
            }
            .width(min: 56, ideal: compact ? 64 : 215, max: compact ? 96 : 360)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .scrollIndicators(scrollIndicators ? .automatic : .never)
        .focused($tableFocused)
        .contextMenu(forSelectionType: LaunchItem.ID.self) { ids in
            if let id = ids.first, let item = visible.first(where: { $0.id == id }),
               let path = item.revealPath {
                Button("Show in Finder") { item.reveal(path) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            }
        }
    }

    private func refreshLaunchItems() {
        guard !isLoading else { return }
        GlobalConsoleManager.shared.appendOutput("Refreshing launch services...\n", source: CurrentPage.services.title)
        isLoading = true
        selectedService = nil

        Task {
            let items = await loadLaunchItems()

            await MainActor.run {
                self.launchItems = items
                self.lastRefreshDate = Date()
                self.isLoading = false
                GlobalConsoleManager.shared.appendOutput("✓ Loaded \(items.count) launch services\n", source: CurrentPage.services.title)
            }
        }
    }
    
    private func loadLaunchItems() async -> [LaunchItem] {
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var items: [LaunchItem] = []
                
                // First, get runtime status from launchctl list
                let runtimeStatus = self.getRuntimeStatus()
                
                // First pass: collect all embedded plist locations
                let embeddedPlists = self.collectEmbeddedPlists()
                
                // Scan directories for plist files in priority order
                items.append(contentsOf: self.scanLaunchAgents(runtimeStatus: runtimeStatus, embeddedPlists: embeddedPlists))
                items.append(contentsOf: self.scanLaunchDaemons(runtimeStatus: runtimeStatus, embeddedPlists: embeddedPlists))
                
                // Scan app bundles, but skip any labels we've already found
                items.append(contentsOf: self.scanAppBundles(runtimeStatus: runtimeStatus, existingItems: items))
                
                // Add any services found in launchctl but missing plist files
                items.append(contentsOf: self.addMissingRuntimeServices(runtimeStatus: runtimeStatus, existingItems: items))
                
                continuation.resume(returning: items)
            }
        }
    }
    
    private func collectEmbeddedPlists() -> [String: [String]] {
        var embeddedPlists: [String: [String]] = [:]
        let fileManager = FileManager.default
        
        let appPaths = [
            "/Applications",
            "/System/Applications", 
            "/System/Applications/Utilities",
            "~/Applications"
        ]
        
        for basePath in appPaths {
            let expandedPath = NSString(string: basePath).expandingTildeInPath
            guard let apps = try? fileManager.contentsOfDirectory(atPath: expandedPath) else { continue }
            
            for app in apps where app.hasSuffix(".app") {
                let appPath = "\(expandedPath)/\(app)"
                
                let possiblePaths = [
                    "\(appPath)/Contents/Library/LaunchAgents",
                    "\(appPath)/Contents/Library/LaunchDaemons",
                    "\(appPath)/Contents/Resources/LaunchAgents",
                    "\(appPath)/Contents/Resources/LaunchDaemons",
                    "\(appPath)/Contents/XPCServices",
                    "\(appPath)/Contents/Helpers",
                    "\(appPath)/Contents/MacOS"
                ]
                
                for plistPath in possiblePaths {
                    guard let plistFiles = try? fileManager.contentsOfDirectory(atPath: plistPath) else { continue }
                    
                    for filename in plistFiles where filename.hasSuffix(".plist") {
                        let fullPath = "\(plistPath)/\(filename)"
                        let actualLabel = readLabelFromPlist(path: fullPath)
                        let fallbackLabel = String(filename.dropLast(6))
                        let label = actualLabel ?? fallbackLabel
                        
                        if embeddedPlists[label] == nil {
                            embeddedPlists[label] = []
                        }
                        embeddedPlists[label]?.append(fullPath)
                    }
                }
            }
        }
        
        return embeddedPlists
    }
    
    private func scanLaunchAgents(runtimeStatus: [String: (pid: String?, status: String, isLoaded: Bool)], embeddedPlists: [String: [String]]) -> [LaunchItem] {
        let agentPaths = [
            "~/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/System/Library/LaunchAgents"
        ]
        
        return scanPlistDirectory(paths: agentPaths, type: .agent, runtimeStatus: runtimeStatus, embeddedPlists: embeddedPlists)
    }
    
    private func scanLaunchDaemons(runtimeStatus: [String: (pid: String?, status: String, isLoaded: Bool)], embeddedPlists: [String: [String]]) -> [LaunchItem] {
        let daemonPaths = [
            "/Library/LaunchDaemons",
            "/System/Library/LaunchDaemons"
        ]
        
        return scanPlistDirectory(paths: daemonPaths, type: .daemon, runtimeStatus: runtimeStatus, embeddedPlists: embeddedPlists)
    }
    
    private func scanPlistDirectory(paths: [String], type: LaunchItem.LaunchItemType, runtimeStatus: [String: (pid: String?, status: String, isLoaded: Bool)], embeddedPlists: [String: [String]]) -> [LaunchItem] {
        var items: [LaunchItem] = []
        let fileManager = FileManager.default
        
        for path in paths {
            let expandedPath = NSString(string: path).expandingTildeInPath
            
            guard let contents = try? fileManager.contentsOfDirectory(atPath: expandedPath) else { 
                continue
            }
            
            for filename in contents where filename.hasSuffix(".plist") {
                let fullPath = "\(expandedPath)/\(filename)"
                
                // Read the actual Label from the plist file instead of using filename
                let actualLabel = readLabelFromPlist(path: fullPath)
                let fallbackLabel = String(filename.dropLast(6))
                let label = actualLabel ?? fallbackLabel
                
                // Get runtime status
                let runtime = runtimeStatus[label]
                let isLoaded = runtime?.isLoaded ?? false
                let status = runtime?.status ?? "0"
                let pid = runtime?.pid
                
                // Determine domain
                let domain = determineDomainFromPath(expandedPath)
                
                // Create custom status based on loaded state
                let displayStatus = isLoaded ? status : "Not Loaded"
                
                // Get embedded plist paths for this label
                let embeddedPaths = embeddedPlists[label] ?? []
                
                let item = LaunchItem(
                    label: label,
                    path: fullPath,
                    domain: domain,
                    status: displayStatus,
                    pid: pid,
                    type: type,
                    bundlePath: nil,
                    embeddedPlistPaths: embeddedPaths
                )
                
                items.append(item)
            }
        }
        
        return items
    }
    
    private func readLabelFromPlist(path: String) -> String? {
        guard let plistData = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let label = plist["Label"] as? String else {
            return nil
        }
        return label
    }
    
    private func determineDomainFromPath(_ path: String) -> String {
        if path.contains("/System/") {
            return "system"
        } else if path.contains("~/Library/") || path.contains("/Users/") {
            return "user"
        } else {
            return "global"
        }
    }

    private func addMissingRuntimeServices(runtimeStatus: [String: (pid: String?, status: String, isLoaded: Bool)], existingItems: [LaunchItem]) -> [LaunchItem] {
        var items: [LaunchItem] = []
        let existingLabels = Set(existingItems.map { $0.label })
        
        // Find services in runtime status that don't have plist files
        for (label, runtime) in runtimeStatus {
            // Skip if we already found this service via plist scanning
            if existingLabels.contains(label) { continue }
            
            // Only include non-Apple services (to match our filtering)
            if label.hasPrefix("com.apple.") { continue }
            
            // Skip system application instances (these are temporary)
            if label.hasPrefix("application.") { continue }

            // Determine type based on label patterns
            let type: LaunchItem.LaunchItemType
            if label.contains(".helper") || label.contains(".daemon") {
                type = .daemon
            } else if label.contains(".xpc") || label.contains("Service") {
                type = .service
            } else {
                type = .agent
            }
            
            // Determine domain - check if it was found in system vs user context
            let domain = determineRuntimeDomain(for: label, type: type)
            
            // Determine path description - all runtime-only services get the same description
            let pathDescription = "Runtime Only"

            let item = LaunchItem(
                label: label,
                path: pathDescription,
                domain: domain,
                status: runtime.status,
                pid: runtime.pid,
                type: type,
                bundlePath: nil,
                embeddedPlistPaths: []
            )

            items.append(item)
        }
        
        return items
    }

    private func determineRuntimeDomain(for label: String, type: LaunchItem.LaunchItemType) -> String {
        if label.hasPrefix("com.apple.") {
            return "system"
        } else if label.hasPrefix("application.") {
            return "system"
        } else if label.hasPrefix("~/Library/") || label.hasPrefix("/Users/") {
            return "user"
        } else {
            return "global"
        }
    }

    private func getRuntimeStatus() -> [String: (pid: String?, status: String, isLoaded: Bool)] {
        var statusMap: [String: (pid: String?, status: String, isLoaded: Bool)] = [:]
        
        // Get user context services
        let userResult = runDirectShellCommand(command: "launchctl list")
        if userResult.0 {
            parseStatusOutput(userResult.1, into: &statusMap, context: "user")
        }
        
        // Get system context services (requires sudo for full access)
        let systemResult = runDirectShellCommand(command: "sudo launchctl list")
        if systemResult.0 {
            parseStatusOutput(systemResult.1, into: &statusMap, context: "system")
        }
        
        return statusMap
    }
    
    private func parseStatusOutput(_ output: String, into statusMap: inout [String: (pid: String?, status: String, isLoaded: Bool)], context: String) {
        let lines = output.components(separatedBy: .newlines)
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("PID") { continue }
            
            let components = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard components.count >= 3 else { continue }
            
            let pid = components[0] == "-" ? nil : components[0]
            let status = components[1]
            let label = components[2]
            
            // If it appears in launchctl list, it's loaded (regardless of status code)
            statusMap[label] = (pid: pid, status: status, isLoaded: true)
        }
    }

    private func scanAppBundles(runtimeStatus: [String: (pid: String?, status: String, isLoaded: Bool)], existingItems: [LaunchItem]) -> [LaunchItem] {
        var items: [LaunchItem] = []
        let fileManager = FileManager.default
        let existingLabels = Set(existingItems.map { $0.label })
        
        let appPaths = [
            "/Applications",
            "/System/Applications", 
            "/System/Applications/Utilities",
            "~/Applications"
        ]
        
        for basePath in appPaths {
            let expandedPath = NSString(string: basePath).expandingTildeInPath
            guard let apps = try? fileManager.contentsOfDirectory(atPath: expandedPath) else { continue }
            
            for app in apps where app.hasSuffix(".app") {
                let appPath = "\(expandedPath)/\(app)"
                
                // Check multiple possible locations within app bundles
                let possiblePaths = [
                    "\(appPath)/Contents/Library/LaunchAgents",
                    "\(appPath)/Contents/Library/LaunchDaemons",
                    "\(appPath)/Contents/Resources/LaunchAgents",
                    "\(appPath)/Contents/Resources/LaunchDaemons",
                    "\(appPath)/Contents/XPCServices",
                    "\(appPath)/Contents/Helpers",
                    "\(appPath)/Contents/MacOS"
                ]
                
                for plistPath in possiblePaths {
                    guard let plistFiles = try? fileManager.contentsOfDirectory(atPath: plistPath) else { continue }
                    
                    for filename in plistFiles where filename.hasSuffix(".plist") {
                        let fullPath = "\(plistPath)/\(filename)"
                        
                        // Read the actual Label from the plist file instead of using filename
                        let actualLabel = readLabelFromPlist(path: fullPath)
                        let fallbackLabel = String(filename.dropLast(6))
                        let label = actualLabel ?? fallbackLabel
                        
                        // Skip this embedded plist if we already have an item with the same label
                        // This prioritizes system-installed plists over embedded ones
                        if existingLabels.contains(label) {
                            continue
                        }
                        
                        let runtime = runtimeStatus[label]
                        let isLoaded = runtime?.isLoaded ?? false
                        let status = runtime?.status ?? "0"
                        let pid = runtime?.pid
                        
                        // Determine type based on path
                        let type: LaunchItem.LaunchItemType
                        if plistPath.contains("LaunchAgents") {
                            type = .agent
                        } else if plistPath.contains("LaunchDaemons") {
                            type = .daemon
                        } else {
                            type = .service
                        }
                        
                        let displayStatus = isLoaded ? status : "Not Loaded"
                        
                        let item = LaunchItem(
                            label: label,
                            path: fullPath,
                            domain: type == .daemon ? "global" : "user",
                            status: displayStatus,
                            pid: pid,
                            type: type,
                            bundlePath: appPath,
                            embeddedPlistPaths: []
                        )
                        
                        items.append(item)
                    }
                }
            }
        }
        
        return items
    }
}

private extension LaunchItem {
    var processNumber: Int { pid.flatMap { Int($0) } ?? 0 }
    var typeTitle: String { String(localized: String.LocalizationValue(type.rawValue)) }
    var isLoaded: Bool { status != "Not Loaded" }
    var isRunning: Bool { Int(status) == 0 && pid != nil && pid != "-" && pid != "" }

    var statusTitle: String {
        if !isLoaded { return String(localized: "Not Loaded") }
        guard let code = Int(status) else { return status.capitalized }
        if code != 0 { return String(localized: "Error (Exit \(code))") }
        return isRunning ? String(localized: "Running") : String(localized: "Loaded")
    }

    var statusSymbol: String {
        if !isLoaded { return "minus.circle" }
        if statusIsError { return "exclamationmark.triangle" }
        return isRunning ? "play.circle.fill" : "checkmark.circle"
    }

    var statusColor: Color {
        if !isLoaded { return .secondary }
        if statusIsError { return .red }
        return isRunning ? .green : .accentColor
    }

    private var statusIsError: Bool {
        status.localizedCaseInsensitiveContains("error") || (Int(status) ?? 0) != 0
    }

    var plistPath: String? { path.isEmpty || path == "Not found" ? nil : path }
    var revealPath: String? { bundlePath ?? plistPath ?? embeddedPlistPaths.first }

    func reveal(_ file: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
    }
}

private struct ServiceLocation: View {
    let item: LaunchItem

    var body: some View {
        if let target = item.revealPath {
            Menu {
                if let bundle = item.bundlePath {
                    Button("Bundle: \(bundle)") { item.reveal(bundle) }
                }
                if let plist = item.plistPath {
                    Button("Plist: \(plist)") { item.reveal(plist) }
                }
                ForEach(Array(item.embeddedPlistPaths.enumerated()), id: \.offset) { _, path in
                    Button("Also in: \(path)") { item.reveal(path) }
                }
            } label: {
                Text(verbatim: (target as NSString).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Show in Finder")
            .accessibilityValue(Text(verbatim: target))
            .help(Text(verbatim: target))
        } else {
            Text("Not Found").foregroundStyle(ThemeColors.metadataLabel)
        }
    }
}

private struct ServiceActions: View {
    let item: LaunchItem
    let compact: Bool
    let onUpdate: () -> Void
    @State private var isPerformingAction = false

    var body: some View {
        if isPerformingAction {
            ProgressView().controlSize(.small)
        } else if compact {
            actionMenu
        } else {
            // A user-resized column or longer translation can still need a menu.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    stateActions
                    removeAction
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                actionMenu
            }
        }
    }

    private var actionMenu: some View {
        Menu {
            stateActions
            Divider()
            removeAction
        } label: {
            Label("Actions", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel("Actions")
        .accessibilityValue(Text(verbatim: item.label))
        .help("Actions")
    }

    @ViewBuilder private var stateActions: some View {
        if item.isLoaded {
            Button("Stop") { performLaunchctlAction("unload", showConfirmation: true) }
                .help("Unload the service")
            Button("Restart") { performLaunchctlAction("kickstart", showConfirmation: false) }
                .help("Restart the service")
        } else {
            Button("Start") { performLaunchctlAction("load", showConfirmation: false) }
                .help("Load the service")
        }
    }

    private var removeAction: some View {
        Button("Remove", role: .destructive) {
            performLaunchctlAction("remove", showConfirmation: true)
        }
        .help("Remove the service registration")
    }

    private func performLaunchctlAction(_ action: String, showConfirmation: Bool) {
        let actionText = action.capitalized
        let message = "Are you sure you want to \(action) '\(item.label)'?"
        
        if showConfirmation {
            showCustomAlert(
                title: "Confirm \(actionText)",
                message: message,
                style: .warning,
                onOk: {
                    executeLaunchctlCommand(action)
                }
            )
        } else {
            executeLaunchctlCommand(action)
        }
    }
    
    private func executeLaunchctlCommand(_ action: String) {
        isPerformingAction = true

        Task {
            let needsSudo = isDaemonOrSystemService()
            let command: String
            let domain = item.domain == "user" ? "gui/\(getuid())" : "system"

            // Build the appropriate command based on action and privilege needs
            switch action {
            case "load":
                if !item.path.isEmpty && item.path != "Not found" {
                    command = needsSudo ? "sudo launchctl load '\(item.path)'" : "launchctl load '\(item.path)'"
                } else {
                    command = needsSudo ? "sudo launchctl enable \(domain)/\(item.label)" : "launchctl enable \(domain)/\(item.label)"
                }
            case "unload":
                if !item.path.isEmpty && item.path != "Not found" {
                    command = needsSudo ? "sudo launchctl unload '\(item.path)'" : "launchctl unload '\(item.path)'"
                } else {
                    command = needsSudo ? "sudo launchctl disable \(domain)/\(item.label)" : "launchctl disable \(domain)/\(item.label)"
                }
            case "kickstart":
                command = needsSudo ? "sudo launchctl kickstart -k \(domain)/\(item.label)" : "launchctl kickstart -k \(domain)/\(item.label)"
            case "remove":
                command = needsSudo ? "sudo launchctl remove \(item.label)" : "launchctl remove \(item.label)"
            default:
                await MainActor.run {
                    isPerformingAction = false
                }
                return
            }

            var success = false
            var output = ""

            // Execute command based on privilege requirements
            if needsSudo {
                // Use privileged command execution for daemons/system services
                let result = try! await runSUCommand(
                    command,
                    errorContext: "Daemon operation failed",
                    throwOnFailure: false
                )
                success = result.0
                output = result.1
            } else {
                // Use direct shell command for user agents
                let result = await Task.detached {
                    return runDirectShellCommand(command: command)
                }.value
                success = result.0
                output = result.1
                if !success {
                    printOS("User launch command failed: \(output)")
                }
            }

            await MainActor.run {
                isPerformingAction = false

                if success {
                    printOS("Successfully executed: \(command)")
                    // Success - refresh the list after a short delay
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        onUpdate()
                    }
                } else {
                    // Show error
                    showCustomAlert(
                        title: "Action Failed",
                        message: "Failed to \(action) '\(item.label)':\n\(output)",
                        style: .critical
                    )
                }
            }
        }
    }

    private func isDaemonOrSystemService() -> Bool {
        // Check if it's a daemon type
        if item.type == .daemon {
            return true
        }

        // Check if path contains daemon directories
        if item.path.contains("/LaunchDaemons/") ||
            item.path.contains("/System/") ||
            item.label.hasPrefix("com.apple.") {
            return true
        }

        // Check if it's a system domain service
        if item.domain == "system" || item.domain == "global" {
            return true
        }

        return false
    }
}

// Helper function to run shell commands (similar to the one in UndoManager.swift)
private func runDirectShellCommand(command: String) -> (Bool, String) {
    let task = Process()
    task.launchPath = "/bin/sh"
    task.arguments = ["-c", command]
    
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = pipe
    
    task.launch()
    task.waitUntilExit()
    
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let output = String(data: data, encoding: .utf8) ?? ""
    
    return (task.terminationStatus == 0, output)
}
