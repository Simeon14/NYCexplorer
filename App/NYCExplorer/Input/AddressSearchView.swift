import SwiftUI
import MapKit
import NYCExplorerCore
import NYCExplorerMapKit

/// Origin/destination entry by address (Phase 2). Geocoding via MKLocalSearch is the one
/// online feature; the footnote points at the offline fallback (tap the two endpoints on
/// the map). The chosen endpoints are handed back to be snapped + routed like any waypoints.
struct AddressSearchView: View {
    let store: StreetGraphStore
    let region: MKCoordinateRegion
    let onRoute: (Coordinate, Coordinate) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [GeocodeResult] = []
    @State private var start: GeocodeResult?
    @State private var end: GeocodeResult?
    @State private var searching = false

    private let geocoder = GeocodeService()

    var body: some View {
        NavigationStack {
            Form {
                Section("Search") {
                    HStack {
                        TextField("Address or place", text: $query)
                            .onSubmit(runSearch)
                        Button(action: runSearch) {
                            if searching { ProgressView() } else { Image(systemName: "magnifyingglass") }
                        }
                        .disabled(query.isEmpty || searching)
                    }
                }

                if let start {
                    Section("Start") { endpointRow(start, systemImage: "circle.circle.fill") { self.start = nil } }
                }
                if let end {
                    Section("Destination") { endpointRow(end, systemImage: "mappin.circle.fill") { self.end = nil } }
                }

                if !results.isEmpty {
                    Section("Results") {
                        ForEach(results) { result in
                            HStack {
                                Text(result.name).lineLimit(2)
                                Spacer()
                                Button("Start") { start = result }.buttonStyle(.bordered)
                                Button("End") { end = result }.buttonStyle(.bordered)
                            }
                        }
                    }
                }

                Section {
                    Text("Offline? Cancel and tap the two endpoints directly on the map instead — no network needed.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Origin / Destination")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Route") {
                        if let start, let end { onRoute(start.coordinate, end.coordinate) }
                    }
                    .disabled(start == nil || end == nil)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func endpointRow(_ result: GeocodeResult, systemImage: String, clear: @escaping () -> Void) -> some View {
        HStack {
            Label(result.name, systemImage: systemImage)
            Spacer()
            Button("Clear", role: .destructive, action: clear)
                .buttonStyle(.borderless)
        }
    }

    private func runSearch() {
        guard !query.isEmpty else { return }
        searching = true
        Task {
            results = (try? await geocoder.search(query, near: region)) ?? []
            searching = false
        }
    }
}
