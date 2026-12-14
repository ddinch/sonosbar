import Foundation

public enum TransportState: String, Sendable, Equatable, Codable {
    case playing = "PLAYING"
    case paused = "PAUSED_PLAYBACK"
    case stopped = "STOPPED"
    case transitioning = "TRANSITIONING"
    case unknown = "UNKNOWN"

    public init(rawUPnP: String) {
        self = TransportState(rawValue: rawUPnP.uppercased()) ?? .unknown
    }

    public var isPlaying: Bool {
        self == .playing || self == .transitioning
    }
}

public struct NowPlaying: Sendable, Equatable, Codable {
    public var title: String
    public var artist: String
    public var album: String
    public var trackURI: String
    public var isTVInput: Bool

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        trackURI: String = "",
        isTVInput: Bool = false
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.trackURI = trackURI
        self.isTVInput = isTVInput
    }

    public var summaryLine: String? {
        if isTVInput {
            return "TV Audio"
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty && !cleanArtist.isEmpty {
            return "\(cleanTitle) — \(cleanArtist)"
        }
        if !cleanTitle.isEmpty {
            return cleanTitle
        }
        return nil
    }
}

public struct SonosSpeaker: Identifiable, Sendable, Equatable, Codable {
    public let id: String // RINCON UUID
    public var name: String
    public var ip: String
    public var volume: Int
    public var isMuted: Bool
    public var isHomeTheater: Bool
    public var hasBondedSub: Bool

    public init(
        id: String,
        name: String,
        ip: String,
        volume: Int = 25,
        isMuted: Bool = false,
        isHomeTheater: Bool = false,
        hasBondedSub: Bool = false
    ) {
        self.id = id
        self.name = name
        self.ip = ip
        self.volume = max(0, min(100, volume))
        self.isMuted = isMuted
        self.isHomeTheater = isHomeTheater
        self.hasBondedSub = hasBondedSub
    }
}

public struct HomeTheaterAudio: Sendable, Equatable, Codable {
    public var nightSound: Bool
    public var speechEnhancement: Bool

    public init(nightSound: Bool = false, speechEnhancement: Bool = false) {
        self.nightSound = nightSound
        self.speechEnhancement = speechEnhancement
    }
}

public struct SonosGroup: Identifiable, Sendable, Equatable, Codable {
    public var id: String { coordinatorID }
    public var coordinatorID: String
    public var members: [SonosSpeaker]
    public var transportState: TransportState
    public var nowPlaying: NowPlaying
    public var homeTheaterAudio: HomeTheaterAudio?

    public init(
        coordinatorID: String,
        members: [SonosSpeaker],
        transportState: TransportState = .stopped,
        nowPlaying: NowPlaying = NowPlaying(),
        homeTheaterAudio: HomeTheaterAudio? = nil
    ) {
        self.coordinatorID = coordinatorID
        self.members = members
        self.transportState = transportState
        self.nowPlaying = nowPlaying
        self.homeTheaterAudio = homeTheaterAudio
    }

    public var coordinator: SonosSpeaker? {
        members.first(where: { $0.id == coordinatorID }) ?? members.first
    }

    public var isMultiSpeaker: Bool {
        members.count > 1
    }

    public var displayName: String {
        guard let first = coordinator else { return "Group" }
        if members.count <= 1 {
            return first.name
        }
        return "\(first.name) + \(members.count - 1)"
    }
}

public enum DropTarget: Sendable, Equatable, Hashable {
    case group(coordinatorID: String)
    case ungroup
}
