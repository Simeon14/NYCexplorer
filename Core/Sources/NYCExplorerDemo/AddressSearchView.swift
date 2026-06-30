import SwiftUI
import MapKit
import NYCExplorerCore
import NYCExplorerMapKit

/// Origin/destination entry by address (the one online feature; geocoding via MKLocalSearch).
/// The offline fallback is simply to cancel and tap the two endpoints on the map.
struct AddressSearchView: View {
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
        VStack(spacing: 0) {
            HStack {
                Text("Origin / Destination").font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }
            }
            .padding()

            Divider()

            Form {
                Section("Search") {
                    HStack {
                        TextField("Address or place", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(runSearch)
                        Button(action: runSearch) {
                            if searching { ProgressView().controlSize(.small) } else { Image(systemName: "magnifyingglass") }
                        }
                        .disabled(query.isEmpty || searching)
                    }
                }

                if let start {
                    Section("Start") { endpointRow(start, system: "circle.circle.fill") { self.start = nil } }
                }
                if let end {
                    Section("Destination") { endpointRow(end, system: "mappin.circle.fill") { self.end = nil } }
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
                    Text("Offline? Cancel and click the two endpoints directly on the map.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Route") {
                    if let start, let end { onRoute(start.coordinate, end.coordinate) }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(start == nil || end == nil)
            }
            .padding()
        }
        .frame(width: 460, height: 560)
    }

    private func endpointRow(_ result: GeocodeResult, system: String, clear: @escaping () -> Void) -> some View {
        HStack {
            Label(result.name, systemImage: system)
            Spacer()
            Button("Clear", role: .destructive, action: clear).buttonStyle(.borderless)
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
