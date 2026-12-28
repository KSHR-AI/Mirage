import UIKit

/// A small picture of each game someone liked or made, for You.
enum Thumbnail {
    private static let folder = URL.cachesDirectory.appending(path: "Thumbnails")
    private static let memory = NSCache<NSString, UIImage>()

    static func image(_ id: String) -> UIImage? {
        if let image = memory.object(forKey: id as NSString) { return image }
        guard let image = UIImage(contentsOfFile: file(id).path()) else { return nil }
        memory.setObject(image, forKey: id as NSString)
        return image
    }

    static func save(_ picture: UIImage, as id: String) {
        guard picture.size.width > 0 else { return }
        let width: CGFloat = 220
        let size = CGSize(width: width, height: width * picture.size.height / picture.size.width)
        guard let small = picture.preparingThumbnail(of: CGSize(width: size.width * 2, height: size.height * 2)) else { return }
        memory.setObject(small, forKey: id as NSString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? small.jpegData(compressionQuality: 0.8)?.write(to: file(id))
    }

    static func delete(_ id: String) {
        memory.removeObject(forKey: id as NSString)
        try? FileManager.default.removeItem(at: file(id))
    }

    private static func file(_ id: String) -> URL { folder.appending(path: "\(id).jpg") }
}
