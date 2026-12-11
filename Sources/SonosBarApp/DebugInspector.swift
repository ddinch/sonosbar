import AppKit
import SonosCore
import SwiftUI

// MARK: - Demo data & transport

enum DemoData {
    static let sampleGroups: [SonosGroup] = [
        SonosGroup(
            coordinatorID: "RINCON_00000000000101400",
            members: [
                SonosSpeaker(id: "RINCON_00000000000101400", name: "Living Room", ip: "192.0.2.10", volume: 35, isMuted: false),
                SonosSpeaker(id: "RINCON_00000000000201400", name: "Kitchen", ip: "192.0.2.11", volume: 42, isMuted: false),
                SonosSpeaker(id: "RINCON_00000000000301400", name: "Dining Room", ip: "192.0.2.12", volume: 28, isMuted: false),
            ],
            transportState: .playing,
            nowPlaying: NowPlaying(title: "So What", artist: "Miles Davis", album: "Kind of Blue")
        ),
        SonosGroup(
            coordinatorID: "RINCON_00000000000401400",
            members: [
                SonosSpeaker(id: "RINCON_00000000000401400", name: "Bedroom", ip: "192.0.2.13", volume: 18, isMuted: false, isHomeTheater: true)
            ],
            transportState: .playing,
            nowPlaying: NowPlaying(title: "TV Audio", isTVInput: true)
        ),
        SonosGroup(
            coordinatorID: "RINCON_00000000000501400",
            members: [
                SonosSpeaker(id: "RINCON_00000000000501400", name: "Office", ip: "192.0.2.14", volume: 20, isMuted: true, isHomeTheater: true, hasBondedSub: true)
            ],
            transportState: .paused,
            nowPlaying: NowPlaying(title: "Clair de Lune", artist: "Claude Debussy")
        ),
    ]
}

/// In-memory transport for `--demo`: grouping, volume and playback mutate local state, so the
/// live `MenuBarExtra` window can be exercised (resize on group/ungroup) without touching the
/// real speakers on the network.
actor DemoTransport: SonosTransport {
    private var groups: [SonosGroup]

    init(groups: [SonosGroup] = DemoData.sampleGroups) {
        self.groups = groups
    }

    func fetchGroups() async throws -> [SonosGroup] { groups }

    func setVolume(ip: String, volume: Int) async throws {
        mutateSpeaker(ip: ip) { $0.volume = volume }
    }

    func setMute(ip: String, muted: Bool) async throws {
        mutateSpeaker(ip: ip) { $0.isMuted = muted }
    }

    func joinGroup(memberIP: String, coordinatorUUID: String) async throws {
        guard let id = speakerID(ip: memberIP) else { return }
        groups = GroupingPlanner.applying(.join(speakerID: id, targetCoordinatorID: coordinatorUUID), to: groups)
    }

    func ungroup(memberIP: String) async throws {
        guard let id = speakerID(ip: memberIP) else { return }
        groups = GroupingPlanner.applying(.ungroup(speakerID: id), to: groups)
    }

    func play(coordinatorIP: String) async throws { setState(coordinatorIP, .playing) }
    func pause(coordinatorIP: String) async throws { setState(coordinatorIP, .paused) }
    func nextTrack(coordinatorIP: String) async throws {}

    private func setState(_ ip: String, _ state: TransportState) {
        guard let index = groups.firstIndex(where: { $0.coordinator?.ip == ip }) else { return }
        groups[index].transportState = state
    }

    private func speakerID(ip: String) -> String? {
        groups.flatMap(\.members).first { $0.ip == ip }?.id
    }

    private func mutateSpeaker(ip: String, _ body: (inout SonosSpeaker) -> Void) {
        for g in groups.indices {
            if let m = groups[g].members.firstIndex(where: { $0.ip == ip }) {
                body(&groups[g].members[m])
            }
        }
    }
}

// MARK: - Live menu inspector (`--demo --inspect-popover <dir>`)

/// Opens the real menu bar panel, then for each step logs the window and surface state (glass
/// corner radius, shadow, opacity, frame) and captures the window over the live desktop area,
/// while grouping and ungrouping resize it. Used to check the corners and shadow stay clean.
@MainActor
enum PopoverInspector {
    static func runIfRequested(store: SonosStore, controller: MenuBarController) {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--inspect-popover") else { return }
        let dir = URL(fileURLWithPath: args.indices.contains(idx + 1) ? args[idx + 1] : "inspect-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var log = ""

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.0))
            controller.open()
            shadowNumber = controller.shadowWindow.windowNumber
            try? await Task.sleep(for: .seconds(1.2))
            log += await snapshot("1-open", controller.panelWindow, dir: dir)

            if let member = store.groups.first(where: \.isMultiSpeaker)?.members.last {
                store.ungroupSpeaker(speakerID: member.id)
                try? await Task.sleep(for: .milliseconds(120))
                log += await snapshot("2a-mid-ungroup", controller.panelWindow, dir: dir)
                try? await Task.sleep(for: .seconds(2.0))
                log += await snapshot("2-after-ungroup", controller.panelWindow, dir: dir)

                if let target = store.groups.first(where: \.isMultiSpeaker) {
                    store.joinGroup(speakerID: member.id, coordinatorID: target.coordinatorID)
                    try? await Task.sleep(for: .seconds(2.0))
                    log += await snapshot("3-after-join", controller.panelWindow, dir: dir)
                }
                while let multi = store.groups.first(where: \.isMultiSpeaker), let last = multi.members.last {
                    store.ungroupSpeaker(speakerID: last.id)
                    try? await Task.sleep(for: .seconds(1.2))
                }
                try? await Task.sleep(for: .seconds(1.0))
                log += await snapshot("4-all-solo", controller.panelWindow, dir: dir)
                if let coordinator = store.groups.first {
                    for g in store.groups.dropFirst() {
                        if let id = g.members.first?.id {
                            store.joinGroup(speakerID: id, coordinatorID: coordinator.coordinatorID)
                            try? await Task.sleep(for: .seconds(1.2))
                        }
                    }
                }
                try? await Task.sleep(for: .seconds(1.0))
                log += await snapshot("5-all-grouped", controller.panelWindow, dir: dir)
            }
            controller.close()
            try? await Task.sleep(for: .seconds(0.5))
            log += "\nafter close: visible=\(controller.panelWindow.isVisible)\n"
            try? log.write(to: dir.appendingPathComponent("hierarchy.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    private static var shadowNumber = 0

    private static func snapshot(_ name: String, _ window: NSWindow, dir: URL) async -> String {
        var lines = ["\n== \(name)",
                     "\(type(of: window)) frame=\(NSStringFromRect(window.frame)) visible=\(window.isVisible) key=\(window.isKeyWindow) "
                     + "opaque=\(window.isOpaque) shadow=\(window.hasShadow) level=\(window.level.rawValue)",
                     "shadowWindow frame=\(NSStringFromRect(window.childWindows?.first?.frame ?? .zero)) inset=\(window.childWindows?.first.map { $0.frame.width - window.frame.width } ?? -1)"]
        func visit(_ view: NSView, depth: Int) {
            guard depth < 3 else { return }
            var extra = ""
            if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
                extra += " GLASS r=\(glass.cornerRadius)"
            }
            lines.append(String(repeating: "  ", count: depth) + "\(type(of: view)) \(NSStringFromRect(view.frame))\(extra)")
            view.subviews.forEach { visit($0, depth: depth + 1) }
        }
        if let content = window.contentView { visit(content, depth: 0) }
        let ok = await WindowCapture.captureOffMain(windows: [shadowNumber, window.windowNumber], screenRect: window.frame.insetBy(dx: -40, dy: -40),
                                                    to: dir.appendingPathComponent("\(name).png"))
        lines.append("captured=\(ok)")
        return lines.joined(separator: "\n") + "\n"
    }
}
