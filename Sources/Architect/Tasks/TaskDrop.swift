import SwiftUI

/// Where a dragged card would land: before the card `before`, or at the end of the group when that is nil. `group` is
/// the column's id, with the swimlane's in front of it on a board with swimlanes.
struct DropSpot: Equatable {
    var group: String
    var before: UUID?
}

/// Drop target for a card (upper half: before it, lower half: before `next`) or, with no `card`, for the end of a group.
struct TaskDrop: DropDelegate {
    let group: String
    var card: UUID?
    var next: UUID?
    var height: CGFloat = 60
    @Binding var spot: DropSpot?
    /// Gets the dragged ids and the card to go before.
    let perform: (Set<UUID>, UUID?) -> Void

    private func spot(_ info: DropInfo) -> DropSpot {
        guard let card else { return DropSpot(group: group, before: nil) }
        return DropSpot(group: group, before: info.location.y < height / 2 ? card : next)
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        spot = spot(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { if spot?.group == group { spot = nil } }

    func performDrop(info: DropInfo) -> Bool {
        let before = spot(info).before
        spot = nil
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        // A card carries its task ids as text, so text dragged in from elsewhere matches no task and moves nothing.
        _ = provider.loadObject(ofClass: NSString.self) { text, _ in
            let ids = Set((text as? String)?.split(separator: ",").compactMap { UUID(uuidString: String($0)) } ?? [])
            DispatchQueue.main.async { if !ids.isEmpty { perform(ids, before) } }
        }
        return true
    }
}
