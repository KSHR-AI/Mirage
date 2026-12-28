import Foundation
import SwiftUI

/// What people see about a mini app before opening it.
struct AppDetails: Codable, Equatable, Hashable {
    var name = "My app"
    var tagline = ""
    var symbol = "sparkles"
    var color = "blue"
    var ageRating = "4+"

    static let nameLimit = 30
    static let taglineLimit = 80
    static let ageRatings = ["4+", "9+", "13+"]

    /// The model writes these, so replace anything Mirage doesn't offer.
    var tidied: AppDetails {
        var copy = self
        copy.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
        if copy.name.isEmpty { copy.name = "My app" }
        copy.tagline = String(tagline.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.taglineLimit))
        if copy.tagline.isEmpty { copy.tagline = "Made with Mirage" }
        if !AppIcon.symbols.contains(symbol) { copy.symbol = "sparkles" }
        if !AppIcon.colors.contains(color) { copy.color = "blue" }
        if !Self.ageRatings.contains(ageRating) { copy.ageRating = "13+" }
        return copy
    }
}

extension AppDetails {
    /// Whatever the model left out keeps its default.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        func read(_ key: CodingKeys, _ field: inout String) {
            if let value = try? values.decode(String.self, forKey: key) { field = value }
        }
        read(.name, &name)
        read(.tagline, &tagline)
        read(.symbol, &symbol)
        read(.color, &color)
        read(.ageRating, &ageRating)
    }
}

struct AppVersion: Codable, Equatable {
    var details: AppDetails
    var code: String

    /// The form the model writes and reads.
    var file: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(details)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "<!--mirage \(json)-->\n\(code)"
    }
}

/// An app someone posted.
struct PostedApp: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let tagline: String
    let symbol: String
    let color: String
    let ageRating: String
    let creatorId: String
    let creatorName: String
    let createdAt: Double
    let updatedAt: Double
    var remixOf: Credit?
    var underReview: Bool?

    struct Credit: Codable, Hashable {
        struct Original: Codable, Hashable { let id: String; let name: String; let creatorId: String; let creatorName: String }
        /// Missing once the original was taken down.
        let original: Original?
    }

    var details: AppDetails {
        AppDetails(name: name, tagline: tagline, symbol: symbol, color: color, ageRating: ageRating)
    }
    /// Blocking a creator or reporting an app also hides remixes of it.
    func isHidden(by blocks: BlockList, _ history: History) -> Bool {
        if blocks.contains(creatorId) || history.hasReported(id) { return true }
        guard let original = remixOf?.original else { return false }
        return blocks.contains(original.creatorId) || history.hasReported(original.id)
    }

    var link: URL { Config.site.appending(path: "apps/\(id)") }

    static func isID(_ value: String) -> Bool {
        value.wholeMatch(of: /[A-Za-z0-9]{12}/) != nil
    }

    /// The app a link points to: `https://mirageml.com/apps/ID` or `mirage://apps/ID`.
    static func id(in url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        let id: String? = switch url.scheme {
        case "mirage" where url.host() == "apps" && parts.count == 1: parts[0]
        case "https" where url.host() == Config.site.host() && parts.count == 2 && parts[0] == "apps": parts[1]
        default: nil
        }
        return id.flatMap { isID($0) ? $0 : nil }
    }
}

/// The icons creators can pick. `app/apps/schema.ts` holds the same lists.
enum AppIcon {
    static let symbols = [
        "sparkles", "star.fill", "heart.fill", "bolt.fill", "flame.fill", "drop.fill",
        "leaf.fill", "moon.stars.fill", "sun.max.fill", "cloud.fill", "gamecontroller.fill",
        "puzzlepiece.fill", "dice.fill", "trophy.fill", "target", "music.note",
        "paintbrush.fill", "pencil", "camera.fill", "book.fill", "graduationcap.fill",
        "brain.head.profile", "lightbulb.fill", "checklist", "calendar", "clock.fill", "timer",
        "stopwatch.fill", "function", "chart.bar.fill", "dollarsign.circle.fill", "cart.fill",
        "fork.knife", "cup.and.saucer.fill", "dumbbell.fill", "figure.run", "bed.double.fill",
        "house.fill", "map.fill", "airplane", "car.fill", "pawprint.fill", "globe",
        "text.bubble.fill", "gift.fill", "wrench.and.screwdriver.fill", "atom", "waveform",
        "fish.fill", "hare.fill", "bird.fill", "snowflake",
        "flag.checkered", "square.stack.3d.up.fill",
    ]
    static let colors = [
        "blue", "indigo", "purple", "pink", "red", "orange", "green", "teal", "brown", "gray",
    ]

    static func color(_ name: String) -> Color {
        switch name {
        case "indigo": .indigo
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        case "orange": .orange
        case "green": .green
        case "teal": .teal
        case "brown": .brown
        case "gray": .gray
        default: .blue
        }
    }
}
