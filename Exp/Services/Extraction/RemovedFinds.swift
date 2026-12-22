import Foundation

/// Experiences the person removed (through a report, or Delete), so reading the same photo again (a rescan, a
/// retry) doesn't bring them back. Matched by name (`NameMatch`) and one of the photos they came from.
nonisolated struct RemovedFind: Codable, Equatable, Sendable {
    var name: String
    /// `PHAsset.localIdentifier`s and the shared picture's ID.
    var photoIDs: [String]
}

nonisolated struct RemovedFindList: Equatable, Sendable {
    var entries: [RemovedFind] = []

    func contains(name: String, photoID: String) -> Bool {
        entries.contains { $0.photoIDs.contains(photoID) && NameMatch.isSameName($0.name, name) }
    }

    mutating func add(_ find: RemovedFind) {
        guard !find.photoIDs.isEmpty, !entries.contains(find) else { return }
        entries.append(find)
    }

    mutating func remove(_ find: RemovedFind) { entries.removeAll { $0 == find } }
}

/// Kept in UserDefaults on this iPhone.
nonisolated struct RemovedFindStore {
    private let defaults: UserDefaults
    static let key = "removed.finds"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var list: RemovedFindList {
        get {
            let entries = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([RemovedFind].self, from: $0) }
            return RemovedFindList(entries: entries ?? [])
        }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue.entries), forKey: Self.key) }
    }

    func remember(_ find: RemovedFind) {
        var list = self.list
        list.add(find)
        self.list = list
    }

    func forget(_ find: RemovedFind) {
        var list = self.list
        list.remove(find)
        self.list = list
    }
}

extension Experience {
    /// What to remember when this experience is removed or deleted.
    var removedFind: RemovedFind {
        RemovedFind(name: name, photoIDs: [sourceAssetID, sharedImageID].compactMap { $0 } + moreSourceAssetIDs)
    }
}
