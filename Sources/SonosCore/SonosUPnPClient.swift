import Darwin
import Foundation
import Network

public enum SonosClientError: Error, LocalizedError, Sendable {
    case noSpeakersFound
    case invalidURL
    case httpError(statusCode: Int, body: String)
    case malformedResponse

    public var errorDescription: String? {
        switch self {
        case .noSpeakersFound:
            return "No Sonos speakers found on your local network."
        case .invalidURL:
            return "Invalid Sonos speaker address."
        case .httpError(let statusCode, _):
            return "Sonos speaker returned HTTP \(statusCode)."
        case .malformedResponse:
            return "Unexpected response from Sonos speaker."
        }
    }
}

public protocol SonosTransport: Sendable {
    func fetchGroups() async throws -> [SonosGroup]
    func setVolume(ip: String, volume: Int) async throws
    func setMute(ip: String, muted: Bool) async throws
    func joinGroup(memberIP: String, coordinatorUUID: String) async throws
    func ungroup(memberIP: String) async throws
    func play(coordinatorIP: String) async throws
    func pause(coordinatorIP: String) async throws
    func nextTrack(coordinatorIP: String) async throws
    func setNightSound(coordinatorIP: String, enabled: Bool) async throws
    func setSpeechEnhancement(coordinatorIP: String, enabled: Bool) async throws
}

public actor SonosUPnPClient: SonosTransport {
    private let session: URLSession
    private var cachedSeedIPs: [String]
    private static let defaultsKey = "SonosBar.lastKnownSpeakerIPs"

    public init(seedIPs: [String] = []) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 6
        self.session = URLSession(configuration: config)
        let saved = UserDefaults.standard.stringArray(forKey: Self.defaultsKey) ?? []
        self.cachedSeedIPs = Self.deduplicated(seedIPs + saved)
    }

    private static func deduplicated(_ ips: [String]) -> [String] {
        var seen = Set<String>()
        return ips.filter { seen.insert($0).inserted }
    }

    // MARK: - High-Level Operations

    public func fetchGroups() async throws -> [SonosGroup] {
        let topology = try await fetchTopologyWithDiscovery()

        // Only persist known speaker IPs when the set actually changes (avoids disk writes on every poll).
        let freshIPs = Self.deduplicated(topology.flatMap { $0.members.map(\.ip) })
        if !freshIPs.isEmpty && freshIPs != cachedSeedIPs {
            cachedSeedIPs = freshIPs
            UserDefaults.standard.set(cachedSeedIPs, forKey: Self.defaultsKey)
        }

        // Fetch per-speaker volume/mute and per-group playback state concurrently.
        return try await withThrowingTaskGroup(of: SonosGroup.self) { groupTasks in
            for topoGroup in topology {
                groupTasks.addTask {
                    let coordinatorMember = topoGroup.members.first(where: { $0.uuid == topoGroup.coordinatorID })
                        ?? topoGroup.members.first

                    async let speakersResult = self.fetchSpeakerStates(for: topoGroup.members)
                    async let transportResult: (TransportState, NowPlaying) = {
                        guard let coord = coordinatorMember else {
                            return (.stopped, NowPlaying())
                        }
                        return await self.fetchPlaybackState(coordinatorIP: coord.ip)
                    }()

                    let speakers = await speakersResult
                    let (state, nowPlaying) = await transportResult
                    let homeTheaterAudio: HomeTheaterAudio? = if nowPlaying.isTVInput, let coord = coordinatorMember {
                        await self.fetchHomeTheaterAudio(coordinatorIP: coord.ip)
                    } else {
                        nil
                    }
                    return SonosGroup(
                        coordinatorID: topoGroup.coordinatorID,
                        members: GroupingPlanner.sortMembers(speakers, coordinatorID: topoGroup.coordinatorID),
                        transportState: state,
                        nowPlaying: nowPlaying,
                        homeTheaterAudio: homeTheaterAudio
                    )
                }
            }

            var results: [SonosGroup] = []
            for try await group in groupTasks {
                results.append(group)
            }
            return GroupingPlanner.sortGroups(results)
        }
    }

    public func setVolume(ip: String, volume: Int) async throws {
        let clamped = max(0, min(100, volume))
        _ = try await soapCall(
            ip: ip,
            controlPath: "/MediaRenderer/RenderingControl/Control",
            service: "RenderingControl",
            action: "SetVolume",
            body: "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>\(clamped)</DesiredVolume>"
        )
    }

    public func setMute(ip: String, muted: Bool) async throws {
        _ = try await soapCall(
            ip: ip,
            controlPath: "/MediaRenderer/RenderingControl/Control",
            service: "RenderingControl",
            action: "SetMute",
            body: "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredMute>\(muted ? 1 : 0)</DesiredMute>"
        )
    }

    public func joinGroup(memberIP: String, coordinatorUUID: String) async throws {
        _ = try await soapCall(
            ip: memberIP,
            controlPath: "/MediaRenderer/AVTransport/Control",
            service: "AVTransport",
            action: "SetAVTransportURI",
            body: "<InstanceID>0</InstanceID><CurrentURI>x-rincon:\(coordinatorUUID)</CurrentURI><CurrentURIMetaData></CurrentURIMetaData>"
        )
    }

    public func ungroup(memberIP: String) async throws {
        _ = try await soapCall(
            ip: memberIP,
            controlPath: "/MediaRenderer/AVTransport/Control",
            service: "AVTransport",
            action: "BecomeCoordinatorOfStandaloneGroup",
            body: "<InstanceID>0</InstanceID>"
        )
    }

    public func play(coordinatorIP: String) async throws {
        _ = try await soapCall(
            ip: coordinatorIP,
            controlPath: "/MediaRenderer/AVTransport/Control",
            service: "AVTransport",
            action: "Play",
            body: "<InstanceID>0</InstanceID><Speed>1</Speed>"
        )
    }

    public func pause(coordinatorIP: String) async throws {
        _ = try await soapCall(
            ip: coordinatorIP,
            controlPath: "/MediaRenderer/AVTransport/Control",
            service: "AVTransport",
            action: "Pause",
            body: "<InstanceID>0</InstanceID>"
        )
    }

    public func nextTrack(coordinatorIP: String) async throws {
        _ = try await soapCall(
            ip: coordinatorIP,
            controlPath: "/MediaRenderer/AVTransport/Control",
            service: "AVTransport",
            action: "Next",
            body: "<InstanceID>0</InstanceID>"
        )
    }

    public func setNightSound(coordinatorIP: String, enabled: Bool) async throws {
        try await setEQ(ip: coordinatorIP, eqType: "NightMode", value: enabled ? 1 : 0)
    }

    public func setSpeechEnhancement(coordinatorIP: String, enabled: Bool) async throws {
        try await setEQ(ip: coordinatorIP, eqType: "DialogLevel", value: enabled ? 1 : 0)
    }

    private func setEQ(ip: String, eqType: String, value: Int) async throws {
        _ = try await soapCall(
            ip: ip,
            controlPath: "/MediaRenderer/RenderingControl/Control",
            service: "RenderingControl",
            action: "SetEQ",
            body: "<InstanceID>0</InstanceID><EQType>\(eqType)</EQType><DesiredValue>\(value)</DesiredValue>"
        )
    }

    // MARK: - Topology + Discovery

    private func fetchTopologyWithDiscovery() async throws -> [TopologyGroup] {
        // 1. Fast path: race up to 3 cached speaker IPs concurrently (~15ms even if one speaker is offline).
        if !cachedSeedIPs.isEmpty {
            let fastBatch = Array(cachedSeedIPs.prefix(3))
            if let groups = await firstValidTopology(fromIPs: fastBatch) {
                return groups
            }
            for ip in cachedSeedIPs.dropFirst(3) {
                if let groups = try? await queryTopology(fromIP: ip), !groups.isEmpty {
                    return groups
                }
            }
        }

        // 2. UDP SSDP multicast discovery.
        let ssdpIPs = await discoverViaSSDP(timeoutSeconds: 1.5)
        if let groups = await firstValidTopology(fromIPs: ssdpIPs) {
            return groups
        }

        // 3. Bonjour (_sonos._tcp) fallback.
        let bonjourIPs = await discoverViaBonjour(timeoutSeconds: 2.0)
        if let groups = await firstValidTopology(fromIPs: bonjourIPs) {
            return groups
        }

        throw SonosClientError.noSpeakersFound
    }

    private func firstValidTopology(fromIPs ips: [String]) async -> [TopologyGroup]? {
        guard !ips.isEmpty else { return nil }
        return await withTaskGroup(of: [TopologyGroup]?.self) { group in
            for ip in ips {
                group.addTask {
                    guard let result = try? await self.queryTopology(fromIP: ip), !result.isEmpty else {
                        return nil
                    }
                    return result
                }
            }
            for await result in group {
                if let groups = result {
                    group.cancelAll()
                    return groups
                }
            }
            return nil
        }
    }

    private func queryTopology(fromIP ip: String) async throws -> [TopologyGroup] {
        let soap = try await soapCall(
            ip: ip,
            controlPath: "/ZoneGroupTopology/Control",
            service: "ZoneGroupTopology",
            action: "GetZoneGroupState",
            body: ""
        )
        return SonosXMLParser.parseZoneGroupState(fromSOAP: soap)
    }

    private func fetchSpeakerStates(for members: [TopologyMember]) async -> [SonosSpeaker] {
        await withTaskGroup(of: SonosSpeaker.self) { group in
            for member in members {
                group.addTask {
                    async let volXML = try? self.soapCall(
                        ip: member.ip,
                        controlPath: "/MediaRenderer/RenderingControl/Control",
                        service: "RenderingControl",
                        action: "GetVolume",
                        body: "<InstanceID>0</InstanceID><Channel>Master</Channel>"
                    )
                    async let muteXML = try? self.soapCall(
                        ip: member.ip,
                        controlPath: "/MediaRenderer/RenderingControl/Control",
                        service: "RenderingControl",
                        action: "GetMute",
                        body: "<InstanceID>0</InstanceID><Channel>Master</Channel>"
                    )
                    let volume = (await volXML)
                        .flatMap { SonosXMLParser.firstTagValue(named: "CurrentVolume", in: $0) }
                        .flatMap(Int.init) ?? 0
                    let isMuted = (await muteXML)
                        .flatMap { SonosXMLParser.firstTagValue(named: "CurrentMute", in: $0) } == "1"

                    return SonosSpeaker(
                        id: member.uuid,
                        name: member.zoneName,
                        ip: member.ip,
                        volume: volume,
                        isMuted: isMuted,
                        isHomeTheater: member.isHomeTheater,
                        hasBondedSub: member.hasBondedSub
                    )
                }
            }
            var speakers: [SonosSpeaker] = []
            for await speaker in group {
                speakers.append(speaker)
            }
            return speakers
        }
    }

    private func fetchPlaybackState(coordinatorIP: String) async -> (TransportState, NowPlaying) {
        async let transportXML = try? soapCall(
            ip: coordinatorIP,
            controlPath: "/MediaRenderer/AVTransport/Control",
            service: "AVTransport",
            action: "GetTransportInfo",
            body: "<InstanceID>0</InstanceID>"
        )
        async let positionXML = try? soapCall(
            ip: coordinatorIP,
            controlPath: "/MediaRenderer/AVTransport/Control",
            service: "AVTransport",
            action: "GetPositionInfo",
            body: "<InstanceID>0</InstanceID>"
        )

        let rawState = (await transportXML)
            .flatMap { SonosXMLParser.firstTagValue(named: "CurrentTransportState", in: $0) } ?? "STOPPED"
        let state = TransportState(rawUPnP: rawState)
        let nowPlaying = (await positionXML)
            .map { SonosXMLParser.parseNowPlaying(fromPositionInfoSOAP: $0) } ?? NowPlaying()
        return (state, nowPlaying)
    }

    private func fetchHomeTheaterAudio(coordinatorIP: String) async -> HomeTheaterAudio? {
        async let nightXML = try? soapCall(
            ip: coordinatorIP,
            controlPath: "/MediaRenderer/RenderingControl/Control",
            service: "RenderingControl",
            action: "GetEQ",
            body: "<InstanceID>0</InstanceID><EQType>NightMode</EQType>"
        )
        async let dialogXML = try? soapCall(
            ip: coordinatorIP,
            controlPath: "/MediaRenderer/RenderingControl/Control",
            service: "RenderingControl",
            action: "GetEQ",
            body: "<InstanceID>0</InstanceID><EQType>DialogLevel</EQType>"
        )

        let night = (await nightXML).flatMap { SonosXMLParser.parseEQBool(fromSOAP: $0) }
        let speech = (await dialogXML).flatMap { SonosXMLParser.parseEQBool(fromSOAP: $0) }
        guard night != nil || speech != nil else { return nil }
        return HomeTheaterAudio(
            nightSound: night ?? false,
            speechEnhancement: speech ?? false
        )
    }

    // MARK: - SOAP Transport

    private func soapCall(
        ip: String,
        controlPath: String,
        service: String,
        action: String,
        body: String
    ) async throws -> String {
        guard let url = URL(string: "http://\(ip):1400\(controlPath)") else {
            throw SonosClientError.invalidURL
        }

        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:\(action) xmlns:u="urn:schemas-upnp-org:service:\(service):1">
              \(body)
            </u:\(action)>
          </s:Body>
        </s:Envelope>
        """

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = envelope.data(using: .utf8)
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"urn:schemas-upnp-org:service:\(service):1#\(action)\"", forHTTPHeaderField: "SOAPACTION")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SonosClientError.malformedResponse
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        guard (200..<300).contains(http.statusCode) else {
            throw SonosClientError.httpError(statusCode: http.statusCode, body: text)
        }
        return text
    }

    // MARK: - SSDP Multicast Discovery

    private func discoverViaSSDP(timeoutSeconds: Double) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { return [] }
            defer { Darwin.close(sock) }

            var reuse: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

            var tv = timeval(
                tv_sec: Int(timeoutSeconds),
                tv_usec: Int32((timeoutSeconds - floor(timeoutSeconds)) * 1_000_000)
            )
            setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            let msearch = [
                "M-SEARCH * HTTP/1.1",
                "HOST: 239.255.255.250:1900",
                "MAN: \"ssdp:discover\"",
                "MX: 1",
                "ST: urn:schemas-upnp-org:device:ZonePlayer:1",
                "",
                ""
            ].joined(separator: "\r\n")

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = CFSwapInt16HostToBig(1900)
            inet_pton(AF_INET, "239.255.255.250", &addr.sin_addr)

            let payload = Array(msearch.utf8)
            _ = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    sendto(sock, payload, payload.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            var found: [String] = []
            var buffer = [UInt8](repeating: 0, count: 4096)
            let deadline = Date().addingTimeInterval(timeoutSeconds)

            while Date() < deadline {
                let n = recv(sock, &buffer, buffer.count, 0)
                if n <= 0 { break }
                let packet = String(decoding: buffer[0..<n], as: UTF8.self)
                for line in packet.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("location:") {
                        let rawURL = line.dropFirst("location:".count).trimmingCharacters(in: .whitespaces)
                        if let ip = SonosXMLParser.extractIP(fromLocation: rawURL), !found.contains(ip) {
                            found.append(ip)
                        }
                    }
                }
                if !found.isEmpty { break }
            }
            return found
        }.value
    }

    // MARK: - Bonjour (_sonos._tcp) Fallback

    private func discoverViaBonjour(timeoutSeconds: Double) async -> [String] {
        await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "sonosbar.bonjour")
            let browser = NWBrowser(for: .bonjour(type: "_sonos._tcp", domain: "local."), using: .tcp)
            let state = BonjourCollector()

            let finish: @Sendable () -> Void = {
                guard state.markFinished() else { return }
                browser.cancel()
                continuation.resume(returning: state.ips)
            }

            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    if case .service(let name, let type, let domain, _) = result.endpoint {
                        let endpoint = NWEndpoint.service(name: name, type: type, domain: domain, interface: nil)
                        let conn = NWConnection(to: endpoint, using: .tcp)
                        conn.stateUpdateHandler = { connState in
                            if case .ready = connState,
                               let remote = conn.currentPath?.remoteEndpoint,
                               case .hostPort(let host, _) = remote {
                                let rawHost = "\(host)"
                                let cleaned = rawHost.components(separatedBy: "%").first ?? rawHost
                                if cleaned.contains(".") {
                                    state.add(ip: cleaned)
                                    conn.cancel()
                                    finish()
                                }
                            } else if case .failed = connState {
                                conn.cancel()
                            }
                        }
                        conn.start(queue: queue)
                    }
                }
            }

            browser.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                finish()
            }
        }
    }
}

private final class BonjourCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private(set) var ips: [String] = []

    func add(ip: String) {
        lock.lock()
        defer { lock.unlock() }
        if !ips.contains(ip) {
            ips.append(ip)
        }
    }

    func markFinished() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }
}
