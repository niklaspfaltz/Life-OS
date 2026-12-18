import MapKit
import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Pick the map's design; the map behind updates right away.
struct MapThemePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(MapTheme.all) { theme in
                Button {
                    app.preferences.mapThemeID = theme.id
                } label: {
                    HStack(spacing: StandardSpacing.s) {
                        ThemeSwatch(theme: theme).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(theme.title).font(StandardFont.headline).foregroundStyle(StandardColor.textPrimary)
                            Text(theme.detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                        Spacer()
                        if app.preferences.mapThemeID == theme.id {
                            Image(systemName: "checkmark").foregroundStyle(StandardColor.accent)
                        }
                    }
                }
                .accessibilityAddTraits(app.preferences.mapThemeID == theme.id ? .isSelected : [])
            }
            .navigationTitle("Map design")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// A small sample: streets, a park and water, drawn with the design's treatment.
private struct ThemeSwatch: View {
    let theme: MapTheme

    var body: some View {
        let land: Color = theme.base == .imagery || theme.base == .hybrid ? Color(red: 0.32, green: 0.38, blue: 0.27)
            : (theme.dark ? Color(white: 0.18) : Color(red: 0.95, green: 0.94, blue: 0.9))
        let road: Color = theme.dark ? Color(white: 0.4) : .white
        ZStack {
            land
            Circle().fill(Color(red: 0.55, green: 0.78, blue: 0.5)).frame(width: 20).offset(x: -10, y: 10)
            Rectangle().fill(Color(red: 0.55, green: 0.75, blue: 0.95)).frame(height: 10).offset(y: -14)
            Rectangle().fill(road).frame(width: 5).offset(x: 8)
            Rectangle().fill(Color(red: 0.98, green: 0.82, blue: 0.4)).frame(height: 4).offset(y: 4)
        }
        .mapTreatment(theme)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}

/// Saved destinations: tap to show on the map, swipe to remove.
struct SavedPlacesView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var onShow: (Place) -> Void

    var body: some View {
        NavigationStack {
            List {
                if app.preferences.savedPlaces.isEmpty {
                    Text("Search for a place on the map and tap Save to keep it here.")
                        .foregroundStyle(StandardColor.textSecondary)
                }
                ForEach(app.preferences.savedPlaces) { place in
                    Button {
                        onShow(place)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).foregroundStyle(StandardColor.textPrimary)
                            if let detail = place.detail { Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary) }
                        }
                    }
                }
                .onDelete { app.preferences.savedPlaces.remove(atOffsets: $0) }
                .onMove { app.preferences.savedPlaces.move(fromOffsets: $0, toOffset: $1) }
            }
            .navigationTitle("Saved places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Saved offline areas.
struct OfflineMapsView: View {
    @Environment(\.dismiss) private var dismiss
    let store: OfflineMapStore
    @State private var pendingDelete: OfflineMapArea?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.areas.isEmpty {
                        Text("No areas saved yet. On the map, choose “Save this area offline”.")
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                    ForEach(store.areas) { area in
                        NavigationLink {
                            OfflineMapViewer(store: store, area: area)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(area.name)
                                Text("\(Int(area.spanMeters / 1000)) km · \(MapTheme.theme(id: area.themeID).title) · \(area.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                            }
                        }
                        .swipeActions { Button("Delete", role: .destructive) { pendingDelete = area } }
                    }
                } footer: {
                    Text("Offline areas are pictures of the map at three zoom levels, kept on this device (\(ByteCountFormatter.string(fromByteCount: store.bytesUsed, countStyle: .file))). Apps cannot download Apple's map tiles; for turn-by-turn offline navigation, download the area in Apple Maps as well.")
                        .sectionText()
                }
            }
            .navigationTitle("Offline maps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete this offline area?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let area = pendingDelete { store.delete(area) }
                    pendingDelete = nil
                }
            } message: { Text(pendingDelete?.name ?? "") }
        }
    }
}

/// Save the area around the map's centre.
struct SaveOfflineAreaView: View {
    @Environment(\.dismiss) private var dismiss
    let store: OfflineMapStore
    let center: CLLocationCoordinate2D?
    let theme: MapTheme

    @State private var name = ""
    @State private var span: Double = 6_000
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Home area", text: $name)
                    Picker("Size", selection: $span) {
                        ForEach(OfflineMapArea.sizes, id: \.meters) { Text($0.title).tag($0.meters) }
                    }
                    LabeledContent("Design", value: theme.title)
                } footer: {
                    Text(center == nil ? "Move the map to the area first." : "Saves the area around the centre of the map. Needs a connection while saving.")
                        .sectionText()
                }
                if store.isSaving {
                    Section { ProgressView(value: store.progress) { Text("Saving…") } }
                }
            }
            .navigationTitle("Save offline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(center == nil || store.isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .errorAlert($error)
        }
        .presentationDetents([.medium])
    }

    private func save() async {
        guard let center else { return }
        do {
            _ = try await store.save(name: name.trimmingCharacters(in: .whitespaces), center: center, spanMeters: span, theme: theme)
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "The area could not be saved. Check the connection."
        }
    }
}

/// Shows an offline area; pinch to zoom, swipe between zoom levels.
struct OfflineMapViewer: View {
    let store: OfflineMapStore
    let area: OfflineMapArea

    var body: some View {
        TabView {
            ForEach(Array(area.files.enumerated()), id: \.offset) { index, file in
                if let image = store.image(file) {
                    ZoomableImage(image: image)
                        .overlay(alignment: .bottom) {
                            Text(index == 0 ? "Overview" : index == 1 ? "Closer" : "Detail")
                                .font(StandardFont.caption).padding(6).background(.regularMaterial, in: Capsule()).padding(.bottom, 36)
                        }
                } else {
                    Text("This picture is missing.").foregroundStyle(StandardColor.textSecondary)
                }
            }
        }
        .tabViewStyle(.page)
        .background(Color.black)
        .navigationTitle(area.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ZoomableImage: View {
    let image: UIImage
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnifyGesture()
                    .onChanged { value in scale = min(6, max(1, lastScale * value.magnification)) }
                    .onEnded { _ in
                        lastScale = scale
                        if scale == 1 { offset = .zero; lastOffset = .zero }
                    }
                    .simultaneously(with: DragGesture()
                        .onChanged { value in
                            guard scale > 1 else { return }
                            offset = CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height)
                        }
                        .onEnded { _ in lastOffset = offset })
            )
            .onTapGesture(count: 2) {
                withAnimation { scale = scale > 1 ? 1 : 2.5; lastScale = scale; if scale == 1 { offset = .zero; lastOffset = .zero } }
            }
            .accessibilityLabel("Offline map picture")
    }
}
