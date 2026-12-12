import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

// MARK: Camera

/// The system camera. Only offered where the device has one.
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

// MARK: Today's photo

/// Journal section: today's photo, or buttons to take or pick one.
struct PhotoOfDaySection: View {
    @Environment(AppModel.self) private var app
    let openAlbum: () -> Void

    var body: some View {
        let _ = app.store.changes.revision
        Section {
            PhotoOfDayCapture(compact: true)
            Button(action: openAlbum) { Label("Photo album", systemImage: "square.grid.3x3") }
                .accessibilityIdentifier("journal.album")
        } header: { Text("Photo of the day").sectionText() }
    }
}

/// Opened by the photo reminder.
struct PhotoOfDaySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if app.journalLock.isOpen {
                List { PhotoOfDayCapture(compact: false) }
            } else {
                JournalLockedView()
            }
        }
        .navigationTitle("Photo of the day")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

/// Shows today's photo, or offers the camera and the photo library.
struct PhotoOfDayCapture: View {
    @Environment(AppModel.self) private var app
    let compact: Bool
    @State private var showsCamera = false
    @State private var picked: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let today = Date()
        let photo = app.store.journal.photoOfTheDay(today)
        Group {
            if let photo, let data = photo.imageData, let image = UIImage(data: data) {
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: compact ? 180 : 320)
                        .clipShape(RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
                        .accessibilityLabel("Today's photo")
                    Text("Today's photo is in your journal. More photos of today go into the entry.")
                        .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            } else {
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    Text("One picture a day. At the end of the year they become your review.")
                        .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                    HStack(spacing: StandardSpacing.s) {
                        if CameraPicker.isAvailable {
                            Button { showsCamera = true } label: { Label("Take photo", systemImage: "camera") }
                                .buttonStyle(SecondaryButtonStyle())
                                .accessibilityIdentifier("photoOfDay.camera")
                        }
                        PhotosPicker(selection: $picked, matching: .images) {
                            Label("Choose", systemImage: "photo.on.rectangle")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("photoOfDay.library")
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showsCamera) {
            CameraPicker { image in
                guard let data = image.jpegData(compressionQuality: 0.9) else { return }
                save(ImageDownscaler.jpeg(data))
            }
            .ignoresSafeArea()
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    save(ImageDownscaler.jpeg(data))
                } else {
                    error = "The photo could not be loaded."
                }
                picked = nil
            }
        }
        .errorAlert($error)
    }

    private func save(_ data: Data) {
        do { try app.store.journal.addPhotoOfTheDay(data, day: Date()) } catch {
            self.error = "The photo could not be saved: \(error.localizedDescription)"
        }
    }
}

// MARK: Album

/// One photo per day, by year, with the year in review.
struct PhotoAlbumView: View {
    @Environment(AppModel.self) private var app
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var viewing: DayPhotoRef?
    @State private var reviewing = false

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.journal.calendar
        let review = PhotoYearReview.build(photos: app.store.journal.photoRefs(), year: year, today: Date(), calendar: calendar)
        let years = availableYears(calendar: calendar)
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.m) {
                if years.count > 1 {
                    FlowLayout(spacing: StandardSpacing.xs) {
                        ForEach(years, id: \.self) { y in FilterChip(String(y), selected: y == year) { year = y } }
                    }
                }
                StatRow {
                    StatTile("Days", value: "\(review.daysWithPhoto)")
                    StatTile("Of the year", value: "\(Int((review.coverage * 100).rounded()))%")
                    StatTile("Best run", value: "\(review.longestStreak) d")
                }
                if review.isEmpty {
                    EmptyStateView(symbol: "photo.on.rectangle.angled", title: "No photos in \(String(year))",
                                   message: "Add a photo of the day in the journal; one per day shows up here.")
                } else {
                    Button { reviewing = true } label: { Label("Play \(String(year)) in review", systemImage: "play.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("album.review")
                    ForEach(review.months) { month in
                        Text(month.start.formatted(.dateTime.month(.wide))).font(StandardFont.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                            ForEach(month.photos) { ref in
                                Button { viewing = ref } label: {
                                    AlbumTile(ref: ref)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(ref.day.formatted(date: .complete, time: .omitted))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, StandardSpacing.screenMargin)
            .padding(.vertical, StandardSpacing.m)
        }
        .standardScreen()
        .navigationTitle("Photo album")
        .sheet(item: $viewing) { ref in
            PhotoPager(photos: review.photos, start: ref)
        }
        .fullScreenCover(isPresented: $reviewing) { YearInReviewView(review: review) }
    }

    private func availableYears(calendar: Calendar) -> [Int] {
        let current = calendar.component(.year, from: Date())
        let years = Set(app.store.journal.photoRefs().map { calendar.component(.year, from: $0.day) }).union([current])
        return years.sorted(by: >)
    }
}

/// A square thumbnail with the day number.
struct AlbumTile: View {
    @Environment(AppModel.self) private var app
    let ref: DayPhotoRef

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { PhotoImage(id: ref.id, thumbnail: true).scaledToFill() }
                .clipped()
            Text(ref.day.formatted(.dateTime.day()))
                .font(StandardFont.caption.weight(.semibold)).foregroundStyle(.white)
                .shadow(radius: 2).padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: StandardRadius.small, style: .continuous))
    }
}

/// Loads a journal photo by id. Thumbnails are decoded small so a year of photos stays light.
struct PhotoImage: View {
    @Environment(AppModel.self) private var app
    let id: UUID
    var thumbnail = false
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                StandardColor.surface
            }
        }
        .task(id: id) {
            guard let data = app.store.journal.photo(id: id)?.imageData else { return }
            image = thumbnail ? Self.thumbnail(data) : UIImage(data: data)
        }
    }

    static func thumbnail(_ data: Data, side: CGFloat = 300) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return UIImage(data: data) }
        let thumbOptions = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }
}

/// Swipe through the photos of the day.
struct PhotoPager: View {
    @Environment(\.dismiss) private var dismiss
    let photos: [DayPhotoRef]
    @State private var selection: UUID

    init(photos: [DayPhotoRef], start: DayPhotoRef) {
        self.photos = photos
        _selection = State(initialValue: start.id)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(photos) { ref in
                    VStack(spacing: StandardSpacing.s) {
                        PhotoImage(id: ref.id).scaledToFit()
                        Text(ref.day.formatted(date: .complete, time: .omitted))
                            .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                    }
                    .tag(ref.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: Year in review

/// Journal banner in December and January: the year in photos.
struct YearReviewBanner: View {
    @Environment(AppModel.self) private var app
    @State private var reviewing: PhotoYearReview?

    var body: some View {
        let calendar = app.store.journal.calendar
        if let year = PhotoOfTheDay.reviewYear(today: Date(), calendar: calendar) {
            let review = PhotoYearReview.build(photos: app.store.journal.photoRefs(), year: year, today: Date(), calendar: calendar)
            if review.daysWithPhoto >= 3 {
                Section {
                    Button { reviewing = review } label: {
                        HStack(spacing: StandardSpacing.s) {
                            Image(systemName: "sparkles.rectangle.stack").font(.title2).foregroundStyle(StandardColor.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your \(String(year)) in photos").font(StandardFont.headline).foregroundStyle(StandardColor.textPrimary)
                                Text("\(review.daysWithPhoto) days, \(review.months.count) months")
                                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(StandardColor.accent)
                        }
                    }
                    .accessibilityIdentifier("journal.yearReview")
                }
                .fullScreenCover(item: $reviewing) { YearInReviewView(review: $0) }
            }
        }
    }
}

/// Full screen: a title card, the numbers, then every photo of the day, month by month.
struct YearInReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // The big numbers follow the text size too; a year or month shrinks rather than breaks.
    @ScaledMetric(relativeTo: .largeTitle) private var yearSize: CGFloat = 88
    @ScaledMetric(relativeTo: .largeTitle) private var statSize: CGFloat = 52
    @ScaledMetric(relativeTo: .largeTitle) private var closingSize: CGFloat = 40
    let review: PhotoYearReview
    @State private var index = 0
    @State private var playing = true

    /// 0: title, 1: numbers, then one page per photo, then the end card.
    private var pageCount: Int { review.photos.count + 3 }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            page(index)
                .id(index)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            VStack {
                progressBar
                HStack {
                    Spacer()
                    Button { playing.toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                        .accessibilityLabel(playing ? "Pause" : "Play")
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("yearReview.close")
                }
                .font(.title3).foregroundStyle(.white).padding(.horizontal)
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture { location in step(location.x < 120 ? -1 : 1) }
        .task(id: playing) {
            while playing, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(index < 2 ? 3 : 1.6))
                guard playing, !Task.isCancelled else { return }
                if index + 1 >= pageCount { playing = false } else { step(1) }
            }
        }
        .statusBarHidden()
    }

    private var progressBar: some View {
        GeometryReader { geo in
            Capsule().fill(.white.opacity(0.25))
                .overlay(alignment: .leading) {
                    Capsule().fill(.white).frame(width: geo.size.width * CGFloat(index + 1) / CGFloat(pageCount))
                }
        }
        .frame(height: 3)
        .padding(.horizontal).padding(.top, 8)
        .accessibilityHidden(true)
    }

    private func step(_ delta: Int) {
        withAnimation(.easeInOut(duration: 0.35)) { index = min(max(index + delta, 0), pageCount - 1) }
    }

    @ViewBuilder
    private func page(_ i: Int) -> some View {
        if i == 0 {
            VStack(spacing: 12) {
                Text(String(review.year)).font(.system(size: yearSize, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.4)
                Text("A year in photos").font(.title2).opacity(0.7)
            }
        } else if i == 1 {
            VStack(alignment: .leading, spacing: 24) {
                stat("\(review.daysWithPhoto)", "days captured")
                stat("\(Int((review.coverage * 100).rounded()))%", "of the year")
                stat("\(review.longestStreak)", "days in a row at best")
                if let month = review.busiestMonth, let date = Calendar.current.date(from: DateComponents(year: review.year, month: month)) {
                    stat(date.formatted(.dateTime.month(.wide)), "your busiest month")
                }
            }
            .padding(32)
        } else if i - 2 < review.photos.count {
            let ref = review.photos[i - 2]
            VStack(spacing: 12) {
                PhotoImage(id: ref.id).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(ref.day.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline).opacity(0.8)
            }
            .padding(.horizontal, 16).padding(.top, 40)
        } else {
            VStack(spacing: 12) {
                Text("That was \(String(review.year)).").font(.system(size: closingSize, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                Text("Keep going: one photo a day.").font(.title3).opacity(0.7)
                Button("Close") { dismiss() }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).padding(.top)
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: statSize, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.4)
            Text(label).font(.title3).opacity(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}
