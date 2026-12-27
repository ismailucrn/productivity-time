import Foundation
import SwiftData

@Model
final class ActivityRecord {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var normalizedName: String
    var name: String
    var createdAt: Date
    // Optional so stores created before pinning can open without a custom
    // migration. A missing legacy value is interpreted as unpinned.
    var isPinned: Bool?
    // Optional for the same reason. The store assigns a color to legacy records.
    var colorIndex: Int?
    // Optional for the same reason. Activities have no position until the user arranges them,
    // and those without one come last, from oldest to newest.
    var position: Int?

    init(id: UUID, name: String, createdAt: Date, isPinned: Bool = false, colorIndex: Int? = nil) {
        self.id = id
        self.normalizedName = ActivityName.stableCaseInsensitiveKey(name)
        self.name = name
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.colorIndex = colorIndex
    }

    var activity: Activity {
        Activity(id: id, name: try! ActivityName(name), createdAt: createdAt, isPinned: isPinned ?? false, colorIndex: colorIndex ?? 0)
    }
}
