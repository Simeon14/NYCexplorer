import SwiftUI
import SwiftData
import NYCExplorerCore
import NYCExplorerMapKit

/// The home screen: the coverage map plus the route-entry and editing controls. Both input
/// methods (tap-at-each-turn waypoints and origin/destination) and the manual segment toggle
/// run through a single `RouteEditorModel`; saving commits the proposal to coverage.
struct MapScreen: View {
    let store: StreetGraphStore

    @Environment(AppModel.self) private var appModel
    @Environment(\.modelContext) private var context

    @State private var editor: RouteEditorModel?
    @State private var interaction: Interaction = .addWaypoints
    @State private var editingRoute: PersistentRoute?
    @State private var travelDate = Date()
    @State private var banner: Banner?
    @State private var showHistory = false
    @State private var showAddressSearch = false

    enum Interaction: String, CaseIterable, Identifiable {
        case addWaypoints = "Add turns"
        case toggleSegments = "Toggle blocks"
        var id: String { rawValue }
        var systemImage: String { self == .addWaypoints ? "point.topleft.down.curvedto.point.bottomright.up" : "hand.tap" }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            mapLayer
            controlBar
            if let banner { BannerView(banner: banner) }
        }
        .navigationTitle(editingRoute == nil ? "NYCExplorer" : "Editing route")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbarContent }
        .task { if editor == nil { editor = RouteEditorModel(store: store) } }
        .sheet(isPresented: $showHistory) {
            RouteHistoryView(onEdit: beginEditing)
        }
        .sheet(isPresented: $showAddressSearch) {
            AddressSearchView(store: store, region: MapGeometry.region(for: store)) { start, end in
                applyOriginDestination(start: start, end: end)
            }
        }
    }

    // MARK: - Map

    @ViewBuilder private var mapLayer: some View {
        if let editor {
            CoverageMapView(
                store: store,
                coveredSegmentIDs: appModel.coverage.coveredSegmentIDs,
                proposedSegmentIDs: editor.proposedSegmentIDs,
                waypoints: editor.waypointCoordinates,
                stations: appModel.stations,
                onTap: handleTap
            )
            .ignoresSafeArea(edges: .bottom)
        } else {
            ProgressView()
        }
    }

    // MARK: - Controls

    @ViewBuilder private var controlBar: some View {
        if let editor {
            VStack(spacing: 10) {
                Picker("Interaction", selection: $interaction) {
                    ForEach(Interaction.allCases) { mode in
                        Label(mode.rawValue, systemImage: mode.systemImage).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                HStack(spacing: 12) {
                    DatePicker("Day", selection: $travelDate, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)

                    Spacer()

                    Text(proposalSummary(editor))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button { undoLastWaypoint() } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(editor.waypoints.isEmpty)
                    Button(role: .destructive) { clear() } label: { Image(systemName: "trash") }
                        .disabled(!editor.hasProposal && editor.waypoints.isEmpty)
                    Button(editingRoute == nil ? "Save" : "Update") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!editor.hasProposal)
                }
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { showAddressSearch = true } label: { Label("Address", systemImage: "magnifyingglass") }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showHistory = true } label: { Label("History", systemImage: "list.bullet") }
        }
    }

    // MARK: - Actions

    private func handleTap(_ coordinate: Coordinate) {
        guard let editor else { return }
        switch interaction {
        case .addWaypoints:
            if !editor.appendWaypoint(at: coordinate) {
                flash(.warning("That tap isn’t on a street — tap a road to add a turn."))
            } else if editor.lastError == .noRouteFound {
                flash(.warning("No route to that point. Add an intermediate turn."))
            }
        case .toggleSegments:
            editor.toggleSegment(at: coordinate)
            if editor.lastError == .tapNotOnStreet {
                flash(.warning("Tap directly on a block to toggle it."))
            }
        }
    }

    private func undoLastWaypoint() {
        guard let editor, !editor.waypoints.isEmpty else { return }
        editor.removeWaypoint(at: editor.waypoints.count - 1)
    }

    private func clear() {
        editor?.reset()
        editingRoute = nil
    }

    private func save() {
        guard let editor, editor.hasProposal else { return }
        let day = CalendarDay(travelDate)
        if let editingRoute {
            appModel.updateRoute(editingRoute, from: editor, in: context)
        } else {
            appModel.createRoute(from: editor, day: day, in: context)
        }
        editor.reset()
        editingRoute = nil
        flash(.success("Saved — those blocks are now covered."))
    }

    private func beginEditing(_ route: PersistentRoute) {
        showHistory = false
        guard let editor else { return }
        editor.load(waypoints: route.snapResults,
                    added: Set(route.addedSegmentIDs),
                    removed: Set(route.removedSegmentIDs))
        editingRoute = route
        travelDate = route.calendarDay.startOfDay() ?? Date()
        interaction = .addWaypoints
    }

    private func applyOriginDestination(start: Coordinate, end: Coordinate) {
        showAddressSearch = false
        guard let editor else { return }
        editor.reset()
        editingRoute = nil
        guard editor.appendWaypoint(at: start), editor.appendWaypoint(at: end) else {
            flash(.warning("Couldn’t place those endpoints on a street."))
            return
        }
        if editor.lastError == .noRouteFound {
            flash(.warning("No route between those addresses."))
        }
    }

    private func proposalSummary(_ editor: RouteEditorModel) -> String {
        let blocks = editor.proposedSegmentIDs.count
        let meters = editor.proposedSegmentIDs.reduce(0.0) { $0 + (store.segments[$1]?.lengthM ?? 0) }
        guard blocks > 0 else { return "Tap to add turns" }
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

// MARK: - Banner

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
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .foregroundStyle(banner.kind == .success ? Color.green : Color.orange)
            .padding(.top, 12)
            .frame(maxHeight: .infinity, alignment: .top)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
