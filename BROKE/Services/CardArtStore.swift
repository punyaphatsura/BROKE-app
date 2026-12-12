//
//  CardArtStore.swift
//  BROKE
//

import UIKit

/// Card art downloaded for cards added from the catalog, one PNG per card id in Application Support.
final class CardArtStore {
    static let shared = CardArtStore(directory: URL.applicationSupportDirectory.appendingPathComponent("CardArt"))
    /// Wider art is scaled down to this many pixels on save.
    static let maxWidth: CGFloat = 720

    private let directory: URL
    private let cache = NSCache<NSUUID, UIImage>()

    init(directory: URL) {
        self.directory = directory
    }

    private func file(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).png") }

    func image(for id: UUID) -> UIImage? {
        if let hit = cache.object(forKey: id as NSUUID) { return hit }
        guard let image = UIImage(contentsOfFile: file(id).path) else { return nil }
        cache.setObject(image, forKey: id as NSUUID)
        return image
    }

    /// Scales `data` down to `maxWidth` and stores it for `id`. Throws when `data` is not an image.
    func save(_ data: Data, for id: UUID) throws {
        guard let source = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        let pixels = CGSize(width: source.size.width * source.scale, height: source.size.height * source.scale)
        let ratio = min(1, Self.maxWidth / pixels.width)
        let size = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let png = scaled.pngData() else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: file(id), options: .atomic)
        cache.setObject(scaled, forKey: id as NSUUID)
    }

    func download(_ url: URL, for id: UUID) async throws {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try save(data, for: id)
    }
}
