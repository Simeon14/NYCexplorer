import SwiftUI
import SwiftData
import NYCExplorerCore

/// Route history (Phase 3): every saved route with its day and size, edit on tap (possible
/// because waypoints persist, R1.3) and delete with the shared-block-safe coverage diff (R2.4).
struct RouteHistoryView: View {
    var onEdit: (PersistentRoute) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var appModel
    @Environment(\.modelContext) private var context
    @Query(sort: \PersistentRoute.createdAt, order: .reverse) private var routes: [PersistentRoute]

    var body: some View {
        NavigationStack {
            Group {
                if routes.isEmpty {
                    ContentUnavailableView("No routes yet",
                                           systemImage: "map",
                                           description: Text("Tap turns on the map and save your first route."))
                } else {
                    List {
                        ForEach(routes) { route in
                            Button { onEdit(route) } label: { row(route) }
                                .buttonStyle(.plain)
                        }
                        .onDelete(perform: delete)
                    }
                }
            }
            .navigationTitle("Route History")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ route: PersistentRoute) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up.fill")
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(dayLabel(route.calendarDay)).font(.headline)
                Text("\(route.routedSegmentIDs.count) blocks · \(route.waypoints.count) turns")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func delete(_ offsets: IndexSet) {
        for index in offsets { appModel.deleteRoute(routes[index], in: context) }
    }

    private func dayLabel(_ day: CalendarDay) -> String {
        if let date = day.startOfDay() {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        return String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
    }
}
