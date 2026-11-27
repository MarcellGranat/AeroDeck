import Foundation

/// Which AeroSpace workspaces each AeroDeck workspace is open on. A fixed one has at
/// most one; a template can have several. A number belongs to one workspace only.
struct OpenRegistry: Equatable {
    /// Workspace id -> AeroSpace workspaces, oldest first.
    private(set) var map: [String: [String]] = [:]

    func numbers(of id: String) -> [String] { map[id] ?? [] }

    /// `id` opened on `target`: whatever was recorded there before loses it.
    mutating func claim(_ target: String, for id: String, single: Bool) {
        release(target)
        map[id] = (single ? [] : numbers(of: id)) + [target]
    }

    mutating func release(_ target: String) {
        keep { $0 != target }
    }

    mutating func remove(_ target: String, from id: String) {
        map[id] = numbers(of: id).filter { $0 != target }
        if numbers(of: id).isEmpty { map[id] = nil }
    }

    mutating func relocate(from: String, to: String) {
        map = map.mapValues { $0.map { $0 == from ? to : $0 } }
    }

    /// Drop every number `isOpen` rejects.
    mutating func keep(_ isOpen: (String) -> Bool) {
        map = map.mapValues { $0.filter(isOpen) }.filter { !$0.value.isEmpty }
    }

    init(map: [String: [String]] = [:]) { self.map = map }
}
