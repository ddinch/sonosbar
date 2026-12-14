import AppKit
import SonosCore
import SwiftUI

private struct GroupFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct UngroupFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() { value = next }
    }
}

/// The menu, laid out like the macOS 26/27 Sound and Wi-Fi menu extras: a bold title, plain
/// sections on the glass divided by hairlines, circular device badges, system sliders, and
/// menu rows at the bottom. It draws no surface of its own; the panel's glass is the surface.
struct PopoverView: View {
    @Bindable var store: SonosStore
    var updater: AppUpdater = AppUpdater(disabled: true)
    var maxListHeight: CGFloat = 520
    var onHeightChange: ((CGFloat) -> Void)?

    @State private var groupFrames: [String: CGRect] = [:]
    @State private var ungroupFrame: CGRect?
    @State private var listHeight: CGFloat = 0

    static let dragSpaceName = "sonos-menu-space"

    var body: some View {
        content
            .frame(width: NativeMenuMetrics.shellWidth)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                onHeightChange?(height)
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, NativeMenuMetrics.contentInset)
                .padding(.top, 6)
                .padding(.bottom, NativeMenuMetrics.headerBottomGap)

            separator

            speakerList

            separator

            footer
                .padding(.horizontal, NativeMenuMetrics.plateInset)
                .padding(.top, NativeMenuMetrics.separatorPadding)
                .padding(.bottom, 1)
        }
        .overlay(alignment: .topLeading) {
            if let dragged = store.draggedSpeaker {
                DragChip(speaker: dragged, target: store.activeDropTarget, store: store)
                    .position(x: clampedDragX(store.dragLocation.x), y: store.dragLocation.y - 14)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .coordinateSpace(name: Self.dragSpaceName)
        .onPreferenceChange(GroupFramePreferenceKey.self) { next in
            if groupFrames != next { groupFrames = next }
        }
        .onPreferenceChange(UngroupFramePreferenceKey.self) { next in
            if ungroupFrame != next { ungroupFrame = next }
        }
    }

    private var separator: some View {
        NativeMenuSeparator()
            .padding(.horizontal, NativeMenuMetrics.contentInset)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Sonos")
                .font(.system(size: 13, weight: .bold))
            Spacer(minLength: 8)
            Text(headerStatus)
                .font(.system(size: 12))
                .foregroundStyle(store.isDragging ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .contentTransition(.opacity)
                .animation(SonosMotion.quickSettle, value: headerStatus)
        }
        .frame(minHeight: 18)
    }

    private var headerStatus: String {
        if let target = store.activeDropTarget {
            switch target {
            case .group(let coordinatorID): return "Group with \(store.groupName(for: coordinatorID))"
            case .ungroup: return "Release to ungroup"
            }
        }
        if store.isDragging {
            return store.draggedSpeakerIsInMultiGroup ? "Drop on a room, or below to ungroup" : "Drop on a room to group"
        }
        if store.groups.isEmpty {
            return store.isRefreshing ? "Searching…" : ""
        }
        let playing = store.groups.filter { $0.transportState.isPlaying }.count
        if playing > 0 {
            return playing == 1 ? "1 group playing" : "\(playing) groups playing"
        }
        let rooms = store.totalSpeakerCount
        return rooms == 1 ? "1 room" : "\(rooms) rooms"
    }

    // MARK: Speaker list

    @ViewBuilder
    private var speakerList: some View {
        if store.groups.isEmpty {
            emptyState
                .padding(.horizontal, NativeMenuMetrics.contentInset)
                .padding(.vertical, 12)
        } else {
            let stack = groupStack
            if needsScrolling {
                ScrollView(.vertical) {
                    stack.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(max(listHeight, 1), maxListHeight))
            } else {
                stack
            }
        }
    }

    /// Only a very large household needs to scroll; everyone else gets a plain list.
    private var needsScrolling: Bool {
        CGFloat(store.totalSpeakerCount) * (NativeMenuMetrics.speakerRowHeight + 10) > maxListHeight
    }

    private var groupStack: some View {
        let sections = MenuSections(groups: store.groups)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sections.headed.enumerated()), id: \.element.id) { index, group in
                if index > 0 { separator }
                GroupSection(group: group, store: store, groupFrames: groupFrames, ungroupFrame: ungroupFrame)
            }
            if !sections.idle.isEmpty {
                if !sections.headed.isEmpty { separator }
                IdleRoomsSection(groups: sections.idle, store: store, groupFrames: groupFrames, ungroupFrame: ungroupFrame)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            if store.isRefreshing || store.lastUpdated == nil && store.errorMessage == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for Sonos speakers…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(store.errorMessage == nil ? "No Sonos Speakers Found" : "Couldn’t Reach Sonos")
                    .font(.system(size: 13, weight: .medium))
                Text("Make sure this Mac is on the same network as your speakers.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Footer

    private var footer: some View {
        let showUngroupZone = store.draggedSpeakerIsInMultiGroup
        return ZStack {
            VStack(spacing: 0) {
                Button {
                    Task { await store.refresh(force: true) }
                } label: {
                    if store.isMenuOpen {
                        TimelineView(.periodic(from: .now, by: 15)) { context in
                            NativeMenuRowLabel(title: "Refresh", trailing: store.freshnessText(now: context.date))
                        }
                    } else {
                        NativeMenuRowLabel(title: "Refresh", trailing: store.freshnessText(now: Date()))
                    }
                }
                .buttonStyle(NativeMenuRowButtonStyle())
                .disabled(store.isRefreshing)
                .keyboardShortcut("r", modifiers: .command)

                updateRow

                NativeMenuSeparator()
                    .padding(.horizontal, NativeMenuMetrics.rowTextInset)
                    .padding(.vertical, NativeMenuMetrics.separatorPadding)

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    NativeMenuRowLabel(title: "Quit SonosBar", trailing: "⌘Q")
                }
                .buttonStyle(NativeMenuRowButtonStyle())
                .keyboardShortcut("q", modifiers: .command)
            }
            .opacity(showUngroupZone ? 0 : 1)
            .allowsHitTesting(!showUngroupZone)

            if showUngroupZone {
                UngroupDropZone(isTargeted: store.activeDropTarget == .ungroup)
                    .background {
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: UngroupFramePreferenceKey.self,
                                value: geo.frame(in: .named(Self.dragSpaceName)).insetBy(dx: 0, dy: -6)
                            )
                        }
                    }
                    .transition(.opacity)
            }
        }
        .animation(SonosMotion.quickSettle, value: showUngroupZone)
    }

    @ViewBuilder
    private var updateRow: some View {
        Button {
            updater.handlePrimaryAction()
        } label: {
            switch updater.state {
            case .idle:
                NativeMenuRowLabel(title: "Check for Updates…", trailing: "v\(updater.currentVersionString)")
            case .checking:
                NativeMenuRowLabel(title: "Checking for Updates…", trailing: nil)
            case .upToDate:
                NativeMenuRowLabel(title: "Up to Date", trailing: "v\(updater.currentVersionString)")
            case .available(let release):
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                    Text("Update to v\(release.version.description)")
                    Spacer(minLength: 8)
                    Text("Install")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
            case .downloading(let release):
                NativeMenuRowLabel(title: "Downloading v\(release.version.description)…", trailing: nil)
            case .installing:
                NativeMenuRowLabel(title: "Installing Update…", trailing: nil)
            case .error(_, let releaseURL):
                NativeMenuRowLabel(
                    title: "Update Check Failed",
                    trailing: releaseURL != nil ? "Download" : "Retry"
                )
            }
        }
        .buttonStyle(NativeMenuRowButtonStyle())
        .disabled(updater.isBusy)
        .help(updateHelpText)
    }

    private var updateHelpText: String {
        switch updater.state {
        case .idle:
            return "Check GitHub Releases for a newer version of SonosBar"
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate:
            return "SonosBar v\(updater.currentVersionString) is the latest version"
        case .available(let release):
            return "Download, verify, and install SonosBar v\(release.version.description)"
        case .downloading(let release):
            return "Downloading SonosBar v\(release.version.description)…"
        case .installing:
            return "Installing update and relaunching SonosBar…"
        case .error(let message, _):
            return message
        }
    }

    private func clampedDragX(_ x: CGFloat) -> CGFloat {
        min(max(x, 90), NativeMenuMetrics.shellWidth - 90)
    }
}

/// Groups that have something to show (now playing, or several rooms together) get their own
/// section with a now-playing line; idle single rooms share one quiet section at the end.
struct MenuSections {
    var headed: [SonosGroup] = []
    var idle: [SonosGroup] = []

    init(groups: [SonosGroup]) {
        for group in groups {
            if group.isMultiSpeaker || group.transportState.isPlaying || group.nowPlaying.summaryLine != nil {
                headed.append(group)
            } else {
                idle.append(group)
            }
        }
    }
}

// MARK: - Drop target plumbing

private struct DropTargetFrame: ViewModifier {
    let coordinatorID: String
    let isTargeted: Bool

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    Color.clear.preference(
                        key: GroupFramePreferenceKey.self,
                        value: [coordinatorID: geo.frame(in: .named(PopoverView.dragSpaceName))]
                    )
                }
            }
            .background {
                // Finder-style drop highlight on the plate inset.
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(isTargeted ? 0.16 : 0))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(isTargeted ? 0.9 : 0), lineWidth: 2)
                    }
                    .padding(.horizontal, NativeMenuMetrics.plateInset)
                    .padding(.vertical, 2)
            }
            .animation(SonosMotion.dragNudge, value: isTargeted)
    }
}

private extension View {
    func dropTarget(_ coordinatorID: String, isTargeted: Bool) -> some View {
        modifier(DropTargetFrame(coordinatorID: coordinatorID, isTargeted: isTargeted))
    }
}

// MARK: - Group section

private struct GroupSection: View {
    let group: SonosGroup
    @Bindable var store: SonosStore
    let groupFrames: [String: CGRect]
    let ungroupFrame: CGRect?

    var body: some View {
        VStack(alignment: .leading, spacing: NativeMenuMetrics.speakerRowSpacing) {
            NowPlayingRow(group: group, store: store)
                .padding(.bottom, 2)
            ForEach(group.members) { speaker in
                SpeakerRow(
                    speaker: speaker,
                    group: group,
                    store: store,
                    groupFrames: groupFrames,
                    ungroupFrame: ungroupFrame
                )
            }
        }
        .padding(.horizontal, NativeMenuMetrics.contentInset)
        .padding(.vertical, NativeMenuMetrics.sectionVerticalPadding)
        .dropTarget(group.coordinatorID, isTargeted: store.activeDropTarget == .group(coordinatorID: group.coordinatorID))
    }
}

private struct IdleRoomsSection: View {
    let groups: [SonosGroup]
    @Bindable var store: SonosStore
    let groupFrames: [String: CGRect]
    let ungroupFrame: CGRect?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Other Rooms")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, NativeMenuMetrics.contentInset)
                .padding(.top, NativeMenuMetrics.sectionVerticalPadding)
                .padding(.bottom, 3)
            ForEach(groups) { group in
                ForEach(group.members) { speaker in
                    SpeakerRow(speaker: speaker, group: group, store: store, groupFrames: groupFrames, ungroupFrame: ungroupFrame)
                }
                .padding(.horizontal, NativeMenuMetrics.contentInset)
                .padding(.vertical, NativeMenuMetrics.speakerRowSpacing / 2)
                .dropTarget(group.coordinatorID, isTargeted: store.activeDropTarget == .group(coordinatorID: group.coordinatorID))
            }
        }
        .padding(.bottom, NativeMenuMetrics.sectionVerticalPadding - NativeMenuMetrics.speakerRowSpacing / 2)
    }
}

// MARK: - Now playing

private struct NowPlayingRow: View {
    let group: SonosGroup
    @Bindable var store: SonosStore

    private var isTV: Bool { group.nowPlaying.isTVInput }
    private var isPlaying: Bool { group.transportState.isPlaying }

    var body: some View {
        HStack(spacing: NativeMenuMetrics.badgeTextGap) {
            leading
            titles
            Spacer(minLength: 4)
            trailing
        }
        .frame(minHeight: NativeMenuMetrics.badgeSize)
    }

    @ViewBuilder
    private var leading: some View {
        if isTV {
            Image(systemName: "tv")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: NativeMenuMetrics.badgeSize, height: NativeMenuMetrics.badgeSize)
        } else {
            Button {
                store.togglePlayPause(groupID: group.id)
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(GlyphButtonStyle(size: NativeMenuMetrics.badgeSize))
            .help(isPlaying ? "Pause" : "Play")
            .accessibilityLabel(isPlaying ? "Pause \(group.displayName)" : "Play \(group.displayName)")
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .truncationMode(.tail)
    }

    @ViewBuilder
    private var trailing: some View {
        if isTV, let htAudio = group.homeTheaterAudio {
            HStack(spacing: 5) {
                TVAudioToggleButton(
                    title: "Speech",
                    systemName: "person.wave.2.fill",
                    isOn: htAudio.speechEnhancement,
                    helpText: htAudio.speechEnhancement
                        ? "Speech Enhancement: On — Click to turn off"
                        : "Speech Enhancement: Off — Boost TV dialogue clarity",
                    accessibilityText: "Speech Enhancement"
                ) {
                    store.toggleSpeechEnhancement(groupID: group.id)
                }
                TVAudioToggleButton(
                    title: "Night",
                    systemName: htAudio.nightSound ? "moon.fill" : "moon",
                    isOn: htAudio.nightSound,
                    helpText: htAudio.nightSound
                        ? "Night Sound: On — Click to turn off"
                        : "Night Sound: Off — Reduce loud sounds and boost quiet audio",
                    accessibilityText: "Night Sound"
                ) {
                    store.toggleNightSound(groupID: group.id)
                }
            }
        } else if isPlaying && !isTV {
            Button {
                store.nextTrack(groupID: group.id)
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(GlyphButtonStyle(size: NativeMenuMetrics.badgeSize))
            .help("Next Track")
        }
    }

    private var title: String {
        if isTV { return "TV Audio" }
        let t = group.nowPlaying.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        switch group.transportState {
        case .playing, .transitioning: return "Playing"
        case .paused: return "Paused"
        case .stopped, .unknown: return "Not Playing"
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        let artist = group.nowPlaying.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artist.isEmpty, !isTV { parts.append(artist) }
        if group.isMultiSpeaker { parts.append("\(group.members.count) rooms") }
        if group.transportState == .paused, !isTV, title != "Paused" { parts.append("Paused") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Speaker row

private struct SpeakerRow: View {
    let speaker: SonosSpeaker
    let group: SonosGroup
    @Bindable var store: SonosStore
    let groupFrames: [String: CGRect]
    let ungroupFrame: CGRect?

    @State private var isHovering = false

    private var isBeingDragged: Bool { store.draggedSpeakerID == speaker.id }
    private var isActive: Bool { group.transportState.isPlaying && !speaker.isMuted }

    var body: some View {
        HStack(spacing: 8) {
            // Identity: badge + name. This is the drag handle; the slider keeps its own mouse.
            HStack(spacing: NativeMenuMetrics.badgeTextGap) {
                MenuIconBadge(
                    systemName: speaker.isHomeTheater ? "tv.and.hifispeaker.fill" : "hifispeaker.fill",
                    isActive: isActive,
                    glyphSize: speaker.isHomeTheater ? 10.5 : 12
                )
                VStack(alignment: .leading, spacing: 0) {
                    Text(speaker.name)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if speaker.hasBondedSub {
                        Text("with Sub")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .pointerStyle(isBeingDragged ? .grabActive : .grabIdle)
            .onHover { isHovering = $0 }
            .help(dragHelp)
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(PopoverView.dragSpaceName))
                    .onChanged { value in
                        store.updateDrag(
                            speakerID: speaker.id,
                            location: value.location,
                            groupFrames: groupFrames,
                            ungroupFrame: ungroupFrame
                        )
                    }
                    .onEnded { _ in store.endDrag() }
            )

            VolumeControl(
                speakerName: speaker.name,
                volume: speaker.volume,
                isMuted: speaker.isMuted,
                onToggleMute: { store.toggleMute(speakerID: speaker.id) },
                onChange: { store.setVolume(speakerID: speaker.id, to: $0, immediate: false) },
                onCommit: { store.setVolume(speakerID: speaker.id, to: $0, immediate: true) }
            )
        }
        .frame(height: NativeMenuMetrics.speakerRowHeight)
        .opacity(isBeingDragged ? 0.35 : 1)
        .animation(SonosMotion.quickSettle, value: isBeingDragged)
        .contextMenu { contextMenu }
    }

    private var dragHelp: String {
        group.isMultiSpeaker
            ? "Drag onto another room to move it, or to the bottom of the menu to ungroup"
            : "Drag onto another room to group"
    }

    @ViewBuilder
    private var contextMenu: some View {
        let others = store.groups.filter { $0.coordinatorID != group.coordinatorID }
        if !others.isEmpty {
            Menu("Group With") {
                ForEach(others) { target in
                    Button(target.displayName) {
                        store.joinGroup(speakerID: speaker.id, coordinatorID: target.coordinatorID)
                    }
                }
            }
        }
        if group.isMultiSpeaker {
            Button("Ungroup \(speaker.name)") {
                store.ungroupSpeaker(speakerID: speaker.id)
            }
        }
        Divider()
        Button(speaker.isMuted ? "Unmute" : "Mute") {
            store.toggleMute(speakerID: speaker.id)
        }
        if group.nowPlaying.isTVInput, let htAudio = group.homeTheaterAudio {
            Divider()
            Button(htAudio.speechEnhancement ? "Disable Speech Enhancement" : "Enable Speech Enhancement") {
                store.toggleSpeechEnhancement(groupID: group.id)
            }
            Button(htAudio.nightSound ? "Disable Night Sound" : "Enable Night Sound") {
                store.toggleNightSound(groupID: group.id)
            }
        }
    }
}

// MARK: - Drag affordances

private struct UngroupDropZone: View {
    let isTargeted: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.portrait.and.arrow.right")
                .font(.system(size: 12, weight: .medium))
            Text(isTargeted ? "Release to Ungroup" : "Drop Here to Ungroup")
                .font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(isTargeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: NativeMenuMetrics.plateCornerRadius + 2, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: NativeMenuMetrics.plateCornerRadius + 2, style: .continuous)
                .strokeBorder(
                    isTargeted ? Color.accentColor.opacity(0.9) : Color.primary.opacity(0.22),
                    style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: isTargeted ? [] : [4, 3])
                )
        }
        .animation(SonosMotion.dragNudge, value: isTargeted)
    }
}

/// The room being dragged, as a small glass capsule under the pointer.
private struct DragChip: View {
    let speaker: SonosSpeaker
    let target: DropTarget?
    let store: SonosStore

    var body: some View {
        let label = HStack(spacing: 6) {
            Image(systemName: speaker.isHomeTheater ? "tv.and.hifispeaker.fill" : "hifispeaker.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(speaker.name)
                .font(.system(size: 12, weight: .semibold))
            if let destination {
                Image(systemName: "arrow.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(destination)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)

        if #available(macOS 26.0, *) {
            label.glassEffect(.regular, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        } else {
            label.background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
    }

    private var destination: String? {
        switch target {
        case .group(let coordinatorID): return store.groupName(for: coordinatorID)
        case .ungroup: return "Ungroup"
        case nil: return nil
        }
    }
}
