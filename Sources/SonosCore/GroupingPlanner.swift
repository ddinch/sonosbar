import CoreGraphics
import Foundation

public enum GroupingAction: Sendable, Equatable {
    case join(speakerID: String, targetCoordinatorID: String)
    case ungroup(speakerID: String)
    case noOp
}

public enum GroupingPlanner {
    /// Resolves which drop target contains `point` in the shared list coordinate space.
    /// Returns `nil` if the speaker is hovering over its own current group or outside any target.
    public static func resolveDropTarget(
        draggedSpeakerID: String,
        point: CGPoint,
        groups: [SonosGroup],
        groupFrames: [String: CGRect],
        ungroupFrame: CGRect?
    ) -> DropTarget? {
        guard let sourceGroup = groups.first(where: { $0.members.contains(where: { $0.id == draggedSpeakerID }) }) else {
            return nil
        }

        // Check ungroup drop zone first if speaker belongs to a multi-speaker group.
        if sourceGroup.isMultiSpeaker, let ungroupFrame, ungroupFrame.contains(point) {
            return .ungroup
        }

        // Check other groups.
        for group in groups where group.coordinatorID != sourceGroup.coordinatorID {
            if let frame = groupFrames[group.coordinatorID], frame.contains(point) {
                return .group(coordinatorID: group.coordinatorID)
            }
        }

        return nil
    }

    /// Translates a resolved drop target into a concrete grouping action.
    public static func action(
        for draggedSpeakerID: String,
        droppingOn target: DropTarget?,
        in groups: [SonosGroup]
    ) -> GroupingAction {
        guard let target else { return .noOp }
        guard let sourceGroup = groups.first(where: { $0.members.contains(where: { $0.id == draggedSpeakerID }) }) else {
            return .noOp
        }

        switch target {
        case .ungroup:
            guard sourceGroup.isMultiSpeaker else { return .noOp }
            return .ungroup(speakerID: draggedSpeakerID)
        case .group(let targetCoordinatorID):
            guard targetCoordinatorID != sourceGroup.coordinatorID else { return .noOp }
            guard groups.contains(where: { $0.coordinatorID == targetCoordinatorID }) else { return .noOp }
            return .join(speakerID: draggedSpeakerID, targetCoordinatorID: targetCoordinatorID)
        }
    }

    /// Applies a grouping action optimistically to the local group array so the UI responds
    /// immediately with spring motion before the UPnP confirmation refresh arrives.
    public static func applying(_ action: GroupingAction, to groups: [SonosGroup]) -> [SonosGroup] {
        switch action {
        case .noOp:
            return groups

        case .join(let speakerID, let targetCoordinatorID):
            guard let sourceIndex = groups.firstIndex(where: { $0.members.contains(where: { $0.id == speakerID }) }),
                  let targetIndex = groups.firstIndex(where: { $0.coordinatorID == targetCoordinatorID }),
                  sourceIndex != targetIndex,
                  let speaker = groups[sourceIndex].members.first(where: { $0.id == speakerID }) else {
                return groups
            }

            var updated = groups
            updated[targetIndex].members.append(speaker)
            updated[targetIndex].members = sortMembers(
                updated[targetIndex].members,
                coordinatorID: targetCoordinatorID
            )

            updated[sourceIndex].members.removeAll { $0.id == speakerID }
            if updated[sourceIndex].members.isEmpty {
                updated.remove(at: sourceIndex)
            } else if updated[sourceIndex].coordinatorID == speakerID,
                      let nextCoordinator = updated[sourceIndex].members.first {
                updated[sourceIndex].coordinatorID = nextCoordinator.id
            }

            return sortGroups(updated)

        case .ungroup(let speakerID):
            guard let sourceIndex = groups.firstIndex(where: { $0.members.contains(where: { $0.id == speakerID }) }),
                  groups[sourceIndex].isMultiSpeaker,
                  let speaker = groups[sourceIndex].members.first(where: { $0.id == speakerID }) else {
                return groups
            }

            var updated = groups
            updated[sourceIndex].members.removeAll { $0.id == speakerID }
            if updated[sourceIndex].coordinatorID == speakerID,
               let nextCoordinator = updated[sourceIndex].members.first {
                updated[sourceIndex].coordinatorID = nextCoordinator.id
            }

            let standalone = SonosGroup(
                coordinatorID: speaker.id,
                members: [speaker],
                transportState: .stopped,
                nowPlaying: NowPlaying()
            )
            updated.append(standalone)
            return sortGroups(updated)
        }
    }

    public static func sortMembers(_ members: [SonosSpeaker], coordinatorID: String) -> [SonosSpeaker] {
        members.sorted { lhs, rhs in
            if lhs.id == coordinatorID { return true }
            if rhs.id == coordinatorID { return false }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Keeps actively playing groups first, then alphabetical by coordinator name.
    public static func sortGroups(_ groups: [SonosGroup]) -> [SonosGroup] {
        groups.sorted { lhs, rhs in
            if lhs.transportState.isPlaying != rhs.transportState.isPlaying {
                return lhs.transportState.isPlaying
            }
            let lhsName = lhs.coordinator?.name ?? lhs.coordinatorID
            let rhsName = rhs.coordinator?.name ?? rhs.coordinatorID
            return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
        }
    }
}
