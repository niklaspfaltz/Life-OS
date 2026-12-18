import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import MapKit
import Observation
import StandardCore
import StandardData
import UIKit

/// Saves map pictures of an area to view without a network. MapKit offers apps no tile
/// download, so STANDARD renders the area at three zoom levels with Apple's map renderer and
/// keeps the images on the device (Application Support, not backed up to other services).
@MainActor
@Observable
public final class OfflineMapStore {
    public private(set) var isSaving = false
    public private(set) var progress: Double = 0

    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let directory: URL

    public init(preferences: PreferencesStore, directory: URL) {
        self.preferences = preferences
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public var areas: [OfflineMapArea] { preferences.offlineMaps }

    public func imageURL(_ file: String) -> URL { directory.appendingPathComponent(file) }

    public func image(_ file: String) -> UIImage? { UIImage(contentsOfFile: imageURL(file).path) }

    /// Renders and stores an area. Needs a network while saving.
    public func save(name: String, center: CLLocationCoordinate2D, spanMeters: Double, theme: MapTheme) async throws -> OfflineMapArea {
        guard !isSaving else { throw ToolWriteError("Another area is being saved.") }
        isSaving = true
        progress = 0
        defer { isSaving = false }
        let id = UUID()
        var files: [String] = []
        let spans = OfflineMapArea.levelSpans(spanMeters)
        do {
            for (index, span) in spans.enumerated() {
                let image = try await snapshot(center: center, spanMeters: span, theme: theme)
                guard let data = image.jpegData(compressionQuality: 0.85) else { throw ToolWriteError("The map image could not be stored.") }
                let file = "\(id.uuidString)-\(index).jpg"
                try data.write(to: imageURL(file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                files.append(file)
                progress = Double(index + 1) / Double(spans.count)
            }
        } catch {
            files.forEach { try? FileManager.default.removeItem(at: imageURL($0)) }
            throw error
        }
        let area = OfflineMapArea(id: id, name: name, latitude: center.latitude, longitude: center.longitude,
                                  spanMeters: spanMeters, themeID: theme.id, files: files)
        preferences.offlineMaps.append(area)
        return area
    }

    /// Callers confirm first.
    public func delete(_ area: OfflineMapArea) {
        area.files.forEach { try? FileManager.default.removeItem(at: imageURL($0)) }
        preferences.offlineMaps.removeAll { $0.id == area.id }
    }

    public func deleteAll() {
        areas.forEach(delete)
    }

    public var bytesUsed: Int64 {
        areas.flatMap(\.files).reduce(0) { total, file in
            let size = (try? FileManager.default.attributesOfItem(atPath: imageURL(file).path)[.size] as? NSNumber)?.int64Value ?? 0
            return total + size
        }
    }

    private func snapshot(center: CLLocationCoordinate2D, spanMeters: Double, theme: MapTheme) async throws -> UIImage {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters)
        options.size = CGSize(width: 1400, height: 1400)
        options.scale = 2
        options.preferredConfiguration = configuration(theme)
        options.traitCollection = UITraitCollection(userInterfaceStyle: theme.dark ? .dark : .light)
        let snapshotter = MKMapSnapshotter(options: options)
        let result = try await snapshotter.start()
        return Self.apply(theme, to: result.image)
    }

    private func configuration(_ theme: MapTheme) -> MKMapConfiguration {
        switch theme.base {
        case .standard:
            return MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
        case .muted:
            return MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        case .imagery:
            return MKImageryMapConfiguration(elevationStyle: .flat)
        case .hybrid:
            return MKHybridMapConfiguration(elevationStyle: .flat)
        }
    }

    /// The same colour treatment the live map uses, with Core Image.
    static func apply(_ theme: MapTheme, to image: UIImage) -> UIImage {
        guard theme.hasColorTreatment, var output = CIImage(image: image) else { return image }
        if theme.inverted {
            let invert = CIFilter.colorInvert()
            invert.inputImage = output
            output = invert.outputImage ?? output
        }
        if theme.hueRotation != 0 {
            let hue = CIFilter.hueAdjust()
            hue.inputImage = output
            hue.angle = Float(theme.hueRotation * .pi / 180)
            output = hue.outputImage ?? output
        }
        let controls = CIFilter.colorControls()
        controls.inputImage = output
        controls.saturation = Float(theme.saturation * (1 - theme.grayscale))
        controls.contrast = Float(theme.contrast)
        controls.brightness = Float(theme.brightness)
        output = controls.outputImage ?? output
        if let hex = theme.tintHex, let color = Self.ciColor(hex) {
            let tint = CIFilter.multiplyCompositing()
            tint.inputImage = CIImage(color: color).cropped(to: output.extent)
            tint.backgroundImage = output
            output = tint.outputImage ?? output
        }
        let context = CIContext()
        guard let cg = context.createCGImage(output, from: output.extent) else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func ciColor(_ hex: String) -> CIColor? {
        guard let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { return nil }
        return CIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255)
    }
}
