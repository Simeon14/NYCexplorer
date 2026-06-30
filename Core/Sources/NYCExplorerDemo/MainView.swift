import SwiftUI
import NYCExplorerCore
import NYCExplorerMapKit

/// The app: a route-history sidebar plus the coverage map. Tapping a route in the sidebar
/// loads it for editing; the map supports tap-at-each-turn entry, the manual block toggle,
/// origin/destination search, and per-route travel dates. Coverage updates live via the
/// net-contribution diff and persists through RouteStore.
struct MainView: View {
    let store: RouteStore

    @State private var editor: RouteEditorModel?
    @State private var selection: UUID?            // route being edited; nil == a new route
    @State private var travelDate = Date()
    @State private var interaction: Interaction = .addTurns
    @State private var showAddress = false
    @State private var banner: Banner?

    enum Interaction: String, CaseIterable, Identifiable {
        case addTurns = "Add turns"
        case toggle = "Toggle blocks"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 240, ideal: 290)
        } detail: {
            detail
        }
        .task { if editor == nil, let graph = store.graph { editor = RouteEditorModel(store: graph) } }
        .onChange(of: selection) { _, newValue in loadSelection(newValue) }
        .sheet(isPresented: $showAddress) {
            if let graph = store.graph {
                AddressSearchView(region: MapGeometry.region(for: graph)) { start, end in
                    applyOriginDestination(start: start, end: end)
                }
            }
        }
    }

    // MARK: - Sidebar (history)

    private var sidebar: some View {
        List(selection: $selection) {
            Section {
                ForEach(store.routes) { route in
                    RouteRow(route: route, graph: store.graph)
                        .tag(route.id)
                        .contextMenu {
                            Button(role: .destructive) { delete(route) } label: { Label("Delete", systemImage: "trash") }
                        }
                }
                .onDelete { offsets in offsets.map { store.routes[$0] }.forEach(delete) }
            } header: {
                Text("\(store.routes.count) routes · \(store.coveredCount) blocks covered")
            }
        }
        .navigationTitle("NYCExplorer")
        .toolbar {
            ToolbarItem {
                Button { selection = nil } label: { Label("New route", systemImage: "plus") }
            }
        }
        .overlay {
            if store.routes.isEmpty {
                ContentUnavailableView("No routes yet", systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                                       description: Text("Tap turns on the map and Save your first route."))
            }
        }
    }

    // MARK: - Detail (map + controls)

    private var detail: some View {
        ZStack(alignment: .top) {
            if let editor, let graph = store.graph {
                CoverageMapView(
                    store: graph,
                    coveredSegmentIDs: store.coveredExcluding(selection),
                    proposedSegmentIDs: editor.proposedSegmentIDs,
                    waypoints: editor.waypointCoordinates,
                    stations: store.stations,
                    onTap: handleTap
                )
                .ignoresSafeArea()

                Text(interaction == .addTurns
                     ? "Click a street at each turn, then Save."
                     : "Click a block to toggle whether it’s covered.")
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 12)

                if let banner {
                    BannerView(banner: banner).padding(.top, 56)
                }
            } else {
                ProgressView()
            }
        }
        .safeAreaInset(edge: .bottom) { controlBar }
        .navigationTitle(selection == nil ? "New route" : "Editing route")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showAddress = true } label: { Label("Address", systemImage: "magnifyingglass") }
            }
        }
    }

    @ViewBuilder private var controlBar: some View {
        if let editor {
            HStack(spacing: 14) {
                Picker("", selection: $interaction) {
                    ForEach(Interaction.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()

                DatePicker("", selection: $travelDate, displayedComponents: .date)
                    .labelsHidden()

                Spacer()

                Text(proposalSummary(editor)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)

                Button { if !editor.waypoints.isEmpty { editor.removeWaypoint(at: editor.waypoints.count - 1) } }
                    label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(editor.waypoints.isEmpty)
                Button(role: .destructive) { editor.reset() } label: { Label("Clear", systemImage: "trash") }
                    .disabled(!editor.hasProposal)
                Button(selection == nil ? "Save" : "Update") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!editor.hasProposal)
            }
            .padding(12)
            .background(.bar)
        }
    }

    // MARK: - Actions

    private func handleTap(_ coordinate: Coordinate) {
        guard let editor else { return }
        switch interaction {
        case .addTurns:
            if !editor.appendWaypoint(at: coordinate) {
                flash(.warning("That isn’t on a street — click a road to add a turn."))
            } else if editor.lastError == .noRouteFound {
                flash(.warning("No route to that point. Add an intermediate turn."))
            }
        case .toggle:
            editor.toggleSegment(at: coordinate)
            if editor.lastError == .tapNotOnStreet { flash(.warning("Click directly on a block to toggle it.")) }
        }
    }

    private func loadSelection(_ id: UUID?) {
        guard let editor else { return }
        if let id, let route = store.route(id) {
            editor.load(waypoints: route.snapResults,
                        added: Set(route.addedSegmentIDs),
                        removed: Set(route.removedSegmentIDs))
            travelDate = route.day.startOfDay() ?? Date()
            interaction = .addTurns
        } else {
            editor.reset()
        }
    }

    private func save() {
        guard let editor, editor.hasProposal else { return }
        let day = CalendarDay(travelDate)
        if let id = selection, var existing = store.route(id) {
            existing.day = day
            existing.waypoints = editor.waypoints.map(SavedWaypoint.init)
            existing.routedSegmentIDs = editor.routedSegmentIDs
            existing.addedSegmentIDs = Array(editor.addedSegmentIDs)
            existing.removedSegmentIDs = Array(editor.removedSegmentIDs)
            store.update(existing)
            flash(.success("Route updated."))
        } else {
            let route = SavedRoute(
                day: day,
                waypoints: editor.waypoints.map(SavedWaypoint.init),
                routedSegmentIDs: editor.routedSegmentIDs,
                addedSegmentIDs: Array(editor.addedSegmentIDs),
                removedSegmentIDs: Array(editor.removedSegmentIDs),
                streetDataVersion: store.streetDataVersion)
            store.add(route)
            flash(.success("Saved — those blocks are now covered."))
        }
        editor.reset()
        selection = nil
    }

    private func delete(_ route: SavedRoute) {
        let wasEditing = (selection == route.id)
        store.delete(route)
        if wasEditing { selection = nil }
    }

    private func applyOriginDestination(start: Coordinate, end: Coordinate) {
        showAddress = false
        guard let editor else { return }
        selection = nil
        editor.reset()
        guard editor.appendWaypoint(at: start), editor.appendWaypoint(at: end) else {
            flash(.warning("Couldn’t place those endpoints on a street."))
            return
        }
        if editor.lastError == .noRouteFound { flash(.warning("No route between those addresses.")) }
    }

    private func proposalSummary(_ editor: RouteEditorModel) -> String {
        let blocks = editor.proposedSegmentIDs.count
        guard blocks > 0, let graph = store.graph else { return "Click to start a route" }
        let meters = editor.proposedSegmentIDs.reduce(0.0) { $0 + (graph.segments[$1]?.lengthM ?? 0) }
        return "\(blocks) blocks · \(Distance.milesLabel(fromMeters: meters))"
    }

    private func flash(_ banner: Banner) {
        self.banner = banner
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if self.banner == banner { self.banner = nil }
        }
    }
}

private struct RouteRow: View {
    let route: SavedRoute
    let graph: StreetGraphStore?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(dayLabel).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var dayLabel: String {
        if let date = route.day.startOfDay() { return date.formatted(date: .abbreviated, time: .omitted) }
        return String(format: "%04d-%02d-%02d", route.day.year, route.day.month, route.day.day)
    }

    private var subtitle: String {
        let blocks = route.contribution.netSegmentIDs.count
        let meters = graph.map { route.lengthMeters(in: $0) } ?? 0
        return meters > 0 ? "\(blocks) blocks · \(Distance.milesLabel(fromMeters: meters))" : "\(blocks) blocks"
    }
}

struct Banner: Equatable {
    enum Kind { case success, warning }
    let kind: Kind
    let message: String
    static func success(_ m: String) -> Banner { Banner(kind: .success, message: m) }
    static func warning(_ m: String) -> Banner { Banner(kind: .warning, message: m) }
}

private struct BannerView: View {
    let banner: Banner
    var body: some View {
        Label(banner.message, systemImage: banner.kind == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .foregroundStyle(banner.kind == .success ? Color.green : Color.orange)
    }
}
