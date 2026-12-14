import CoreGraphics
import Foundation
import Observation
import SonosCore
import SwiftUI

@Observable
@MainActor
final class SonosStore {
    var groups: [SonosGroup] = []
    var isRefreshing = false
    var isMenuOpen = false
    var lastUpdated: Date?
    var errorMessage: String?

    // Drag-and-drop state
    var draggedSpeakerID: String?
    var dragLocation: CGPoint = .zero
    var activeDropTarget: DropTarget?

    private let client: any SonosTransport
    private var pollTask: Task<Void, Never>?
    private var volumeSendTasks: [String: Task<Void, Never>] = [:]
    private var volumeLockUntil: [String: Date] = [:]
    private var eqLockUntil: [String: Date] = [:]
    private var pendingMutationUntil: Date?

    init(client: any SonosTransport = SonosUPnPClient()) {
        self.client = client
    }

    /// Preview / demo initializer populated with fixed speaker state.
    init(previewGroups: [SonosGroup], draggedSpeakerID: String? = nil, activeDropTarget: DropTarget? = nil) {
        self.client = NoOpTransport()
        self.groups = previewGroups
        self.lastUpdated = Date()
        self.draggedSpeakerID = draggedSpeakerID
        self.activeDropTarget = activeDropTarget
    }

    var isDragging: Bool {
        draggedSpeakerID != nil
    }

    var draggedSpeaker: SonosSpeaker? {
        guard let draggedSpeakerID else { return nil }
        for group in groups {
            if let speaker = group.members.first(where: { $0.id == draggedSpeakerID }) {
                return speaker
            }
        }
        return nil
    }

    var draggedSpeakerIsInMultiGroup: Bool {
        guard let draggedSpeakerID else { return false }
        return groups.first(where: { $0.members.contains(where: { $0.id == draggedSpeakerID }) })?.isMultiSpeaker ?? false
    }

    var anyPlaying: Bool {
        groups.contains { $0.transportState.isPlaying }
    }

    var totalSpeakerCount: Int {
        groups.reduce(0) { $0 + $1.members.count }
    }

    var playingSpeakerCount: Int {
        groups.filter { $0.transportState.isPlaying }.reduce(0) { $0 + $1.members.count }
    }

    // MARK: - Lifecycle & Polling

    func setMenuOpen(_ open: Bool) {
        guard isMenuOpen != open else { return }
        isMenuOpen = open
        // Restart poll loop so cadence immediately switches between active (4s) and idle (30s).
        if pollTask != nil {
            pollTask?.cancel()
            pollTask = nil
            startPolling(initialRefresh: false)
        }
        if open {
            refreshOnPopoverOpen()
        }
    }

    func startPolling(initialRefresh: Bool = true) {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            guard let self else { return }
            if initialRefresh {
                await self.refresh(force: true)
            }
            while !Task.isCancelled {
                let interval: Duration = self.isMenuOpen ? .seconds(4) : .seconds(30)
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                if !self.isDragging && self.volumeSendTasks.isEmpty {
                    await self.refresh(force: false)
                }
            }
        }
    }

    func refreshOnPopoverOpen() {
        Task { [weak self] in
            await self?.refresh(force: false)
        }
    }

    func refresh(force: Bool = true) async {
        if !force, let pendingMutationUntil, Date() < pendingMutationUntil {
            return
        }
        if isRefreshing { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let fetched = try await client.fetchGroups()
            let now = Date()
            // Preserve local volume and TV EQ toggles for recently touched controls so UI never snaps back.
            let merged = fetched.map { group -> SonosGroup in
                var mutableGroup = group
                mutableGroup.members = group.members.map { speaker in
                    if let lockUntil = volumeLockUntil[speaker.id], now < lockUntil,
                       let existing = findSpeaker(id: speaker.id) {
                        var kept = speaker
                        kept.volume = existing.volume
                        kept.isMuted = existing.isMuted
                        return kept
                    }
                    return speaker
                }
                if let lockUntil = eqLockUntil[group.id], now < lockUntil,
                   let existingHT = groups.first(where: { $0.id == group.id })?.homeTheaterAudio,
                   mutableGroup.nowPlaying.isTVInput {
                    mutableGroup.homeTheaterAudio = existingHT
                }
                return mutableGroup
            }
            let changed = self.groups != merged || self.errorMessage != nil
            if changed {
                if self.isMenuOpen {
                    withAnimation(SonosMotion.settle) {
                        self.groups = merged
                        self.errorMessage = nil
                        self.lastUpdated = now
                    }
                } else {
                    self.groups = merged
                    self.errorMessage = nil
                    self.lastUpdated = now
                }
            } else {
                self.lastUpdated = now
            }
        } catch {
            if groups.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Volume & Mute

    func setVolume(speakerID: String, to newVolume: Int, immediate: Bool = false) {
        let clamped = max(0, min(100, newVolume))
        guard let speaker = findSpeaker(id: speakerID) else { return }

        updateLocalSpeaker(id: speakerID) {
            $0.volume = clamped
            if clamped > 0 && $0.isMuted {
                $0.isMuted = false
            }
        }
        volumeLockUntil[speakerID] = Date().addingTimeInterval(1.5)

        let ip = speaker.ip
        let unmuteNeeded = speaker.isMuted && clamped > 0

        volumeSendTasks[speakerID]?.cancel()
        volumeSendTasks[speakerID] = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(75))
            }
            guard !Task.isCancelled, let self else { return }
            do {
                if unmuteNeeded {
                    try await self.client.setMute(ip: ip, muted: false)
                }
                try await self.client.setVolume(ip: ip, volume: clamped)
            } catch {
                // Next refresh reconciles any transient failure.
            }
            if !Task.isCancelled {
                self.volumeSendTasks[speakerID] = nil
            }
        }
    }

    func toggleMute(speakerID: String) {
        guard let speaker = findSpeaker(id: speakerID) else { return }
        let targetMuted = !speaker.isMuted
        let ip = speaker.ip

        updateLocalSpeaker(id: speakerID) { $0.isMuted = targetMuted }
        volumeLockUntil[speakerID] = Date().addingTimeInterval(1.5)

        Task { [weak self] in
            guard let self else { return }
            try? await self.client.setMute(ip: ip, muted: targetMuted)
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause(groupID: String) {
        guard let idx = groups.firstIndex(where: { $0.id == groupID }),
              let coordinator = groups[idx].coordinator else { return }
        let wasPlaying = groups[idx].transportState.isPlaying
        let ip = coordinator.ip

        groups[idx].transportState = wasPlaying ? .paused : .playing
        pendingMutationUntil = Date().addingTimeInterval(1.2)

        Task { [weak self] in
            guard let self else { return }
            do {
                if wasPlaying {
                    try await self.client.pause(coordinatorIP: ip)
                } else {
                    try await self.client.play(coordinatorIP: ip)
                }
                try? await Task.sleep(for: .milliseconds(700))
                await self.refresh(force: true)
            } catch {
                await self.refresh(force: true)
            }
        }
    }

    func nextTrack(groupID: String) {
        guard let group = groups.first(where: { $0.id == groupID }),
              let coordinator = group.coordinator else { return }
        let ip = coordinator.ip

        Task { [weak self] in
            guard let self else { return }
            try? await self.client.nextTrack(coordinatorIP: ip)
            try? await Task.sleep(for: .milliseconds(800))
            await self.refresh(force: true)
        }
    }

    // MARK: - Home Theater Audio (TV Input)

    func toggleNightSound(groupID: String) {
        guard let idx = groups.firstIndex(where: { $0.id == groupID }),
              let coordinator = groups[idx].coordinator else { return }
        var current = groups[idx].homeTheaterAudio ?? HomeTheaterAudio()
        let target = !current.nightSound
        current.nightSound = target
        groups[idx].homeTheaterAudio = current
        eqLockUntil[groupID] = Date().addingTimeInterval(2.0)

        let ip = coordinator.ip
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.client.setNightSound(coordinatorIP: ip, enabled: target)
            } catch {
                self.eqLockUntil[groupID] = nil
                await self.refresh(force: true)
            }
        }
    }

    func toggleSpeechEnhancement(groupID: String) {
        guard let idx = groups.firstIndex(where: { $0.id == groupID }),
              let coordinator = groups[idx].coordinator else { return }
        var current = groups[idx].homeTheaterAudio ?? HomeTheaterAudio()
        let target = !current.speechEnhancement
        current.speechEnhancement = target
        groups[idx].homeTheaterAudio = current
        eqLockUntil[groupID] = Date().addingTimeInterval(2.0)

        let ip = coordinator.ip
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.client.setSpeechEnhancement(coordinatorIP: ip, enabled: target)
            } catch {
                self.eqLockUntil[groupID] = nil
                await self.refresh(force: true)
            }
        }
    }

    // MARK: - Drag-and-Drop Grouping

    func updateDrag(
        speakerID: String,
        location: CGPoint,
        groupFrames: [String: CGRect],
        ungroupFrame: CGRect?
    ) {
        if draggedSpeakerID != speakerID {
            withAnimation(SonosMotion.quickSettle) {
                draggedSpeakerID = speakerID
            }
        }
        dragLocation = location
        let resolved = GroupingPlanner.resolveDropTarget(
            draggedSpeakerID: speakerID,
            point: location,
            groups: groups,
            groupFrames: groupFrames,
            ungroupFrame: ungroupFrame
        )
        if activeDropTarget != resolved {
            withAnimation(SonosMotion.dragNudge) {
                activeDropTarget = resolved
            }
        }
    }

    func endDrag() {
        guard let speakerID = draggedSpeakerID else { return }
        let target = activeDropTarget

        withAnimation(SonosMotion.dragSettle) {
            draggedSpeakerID = nil
            activeDropTarget = nil
        }

        let action = GroupingPlanner.action(for: speakerID, droppingOn: target, in: groups)
        perform(action)
    }

    /// Abandons an in-flight drag without grouping (menu closed, Esc).
    func cancelDrag() {
        guard draggedSpeakerID != nil else { return }
        draggedSpeakerID = nil
        activeDropTarget = nil
    }

    func joinGroup(speakerID: String, coordinatorID: String) {
        perform(.join(speakerID: speakerID, targetCoordinatorID: coordinatorID))
    }

    func ungroupSpeaker(speakerID: String) {
        perform(.ungroup(speakerID: speakerID))
    }

    private func perform(_ action: GroupingAction) {
        guard action != .noOp else { return }

        // Resolve speaker IP before optimistic mutation
        let targetSpeaker: SonosSpeaker?
        switch action {
        case .join(let speakerID, _), .ungroup(let speakerID):
            targetSpeaker = findSpeaker(id: speakerID)
        case .noOp:
            targetSpeaker = nil
        }
        guard let speaker = targetSpeaker else { return }

        withAnimation(SonosMotion.reorder) {
            groups = GroupingPlanner.applying(action, to: groups)
        }
        pendingMutationUntil = Date().addingTimeInterval(2.0)

        Task { [weak self] in
            guard let self else { return }
            do {
                switch action {
                case .join(_, let targetCoordinatorID):
                    try await self.client.joinGroup(memberIP: speaker.ip, coordinatorUUID: targetCoordinatorID)
                case .ungroup:
                    try await self.client.ungroup(memberIP: speaker.ip)
                case .noOp:
                    break
                }
                try? await Task.sleep(for: .milliseconds(900))
                await self.refresh(force: true)
            } catch {
                await self.refresh(force: true)
            }
        }
    }

    // MARK: - Helpers

    func groupName(for coordinatorID: String) -> String {
        groups.first(where: { $0.coordinatorID == coordinatorID })?.coordinator?.name ?? "Group"
    }

    func freshnessText(now: Date) -> String {
        if isRefreshing && lastUpdated == nil {
            return "Finding speakers…"
        }
        if isRefreshing {
            return "Refreshing…"
        }
        guard let lastUpdated else { return "⌘R" }
        let seconds = Int(max(0, now.timeIntervalSince(lastUpdated)))
        if seconds < 15 { return "Just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        return "\(seconds / 60)m ago"
    }

    private func findSpeaker(id: String) -> SonosSpeaker? {
        for group in groups {
            if let speaker = group.members.first(where: { $0.id == id }) {
                return speaker
            }
        }
        return nil
    }

    private func updateLocalSpeaker(id: String, mutate: (inout SonosSpeaker) -> Void) {
        for gIndex in groups.indices {
            if let mIndex = groups[gIndex].members.firstIndex(where: { $0.id == id }) {
                mutate(&groups[gIndex].members[mIndex])
                return
            }
        }
    }
}

private struct NoOpTransport: SonosTransport {
    func fetchGroups() async throws -> [SonosGroup] { [] }
    func setVolume(ip: String, volume: Int) async throws {}
    func setMute(ip: String, muted: Bool) async throws {}
    func joinGroup(memberIP: String, coordinatorUUID: String) async throws {}
    func ungroup(memberIP: String) async throws {}
    func play(coordinatorIP: String) async throws {}
    func pause(coordinatorIP: String) async throws {}
    func nextTrack(coordinatorIP: String) async throws {}
    func setNightSound(coordinatorIP: String, enabled: Bool) async throws {}
    func setSpeechEnhancement(coordinatorIP: String, enabled: Bool) async throws {}
}
