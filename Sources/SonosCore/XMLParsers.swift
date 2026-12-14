import Foundation

public struct TopologyMember: Sendable, Equatable {
    public let uuid: String
    public let zoneName: String
    public let ip: String
    public let isInvisible: Bool
    public let isHomeTheater: Bool
    public let hasBondedSub: Bool
}

public struct TopologyGroup: Sendable, Equatable {
    public let coordinatorID: String
    public let members: [TopologyMember]
}

public enum SonosXMLParser {
    // MARK: - SOAP Tag Extraction

    public static func firstTagValue(named tagName: String, in xml: String) -> String? {
        // Fast path for flat, unescaped SOAP scalar tags like <CurrentVolume>35</CurrentVolume>
        // (avoids allocating Data + XMLParser ~20 times per poll). Falls back to XMLParser for
        // XML entities (&lt;, &amp;), nested elements, attributes, or namespaced tags.
        let openTag = "<\(tagName)>"
        let closeTag = "</\(tagName)>"
        if let start = xml.range(of: openTag),
           let end = xml.range(of: closeTag, range: start.upperBound..<xml.endIndex) {
            let slice = xml[start.upperBound..<end.lowerBound]
            if !slice.contains("&") && !slice.contains("<") {
                return String(slice)
            }
        }

        let delegate = SingleTagParserDelegate(targetTag: tagName)
        guard let data = xml.data(using: .utf8) else { return nil }
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.value
    }

    // MARK: - ZoneGroupTopology: GetZoneGroupState

    public static func parseZoneGroupState(fromSOAP soapXML: String) -> [TopologyGroup] {
        guard let innerXML = firstTagValue(named: "ZoneGroupState", in: soapXML),
              !innerXML.isEmpty else {
            return []
        }
        return parseZoneGroupStateInner(innerXML)
    }

    public static func parseZoneGroupStateInner(_ innerXML: String) -> [TopologyGroup] {
        guard let data = innerXML.data(using: .utf8) else { return [] }
        let delegate = ZoneGroupStateParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.groups
    }

    // MARK: - AVTransport: GetPositionInfo & DIDL-Lite

    public static func parseNowPlaying(fromPositionInfoSOAP soapXML: String) -> NowPlaying {
        let trackURI = firstTagValue(named: "TrackURI", in: soapXML) ?? ""
        let metaData = firstTagValue(named: "TrackMetaData", in: soapXML) ?? ""

        if trackURI.contains("x-sonos-htastream:") {
            return NowPlaying(title: "TV Audio", artist: "", album: "", trackURI: trackURI, isTVInput: true)
        }

        if metaData.isEmpty || metaData == "NOT_IMPLEMENTED" {
            return NowPlaying(trackURI: trackURI)
        }

        let didl = parseDIDLLite(metaData)
        return NowPlaying(
            title: didl.title,
            artist: didl.artist,
            album: didl.album,
            trackURI: trackURI,
            isTVInput: false
        )
    }

    public static func parseDIDLLite(_ didlXML: String) -> (title: String, artist: String, album: String) {
        guard let data = didlXML.data(using: .utf8) else { return ("", "", "") }
        let delegate = DIDLParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        parser.parse()
        return (delegate.title, delegate.artist, delegate.album)
    }

    public static func parseEQBool(fromSOAP soapXML: String) -> Bool? {
        guard let raw = firstTagValue(named: "CurrentValue", in: soapXML)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let intValue = Int(raw) else {
            return nil
        }
        return intValue > 0
    }

    public static func extractIP(fromLocation location: String) -> String? {
        guard let url = URL(string: location), let host = url.host, !host.isEmpty else {
            return nil
        }
        return host
    }
}

// MARK: - Delegates

private final class SingleTagParserDelegate: NSObject, XMLParserDelegate {
    let targetTag: String
    var value: String?
    private var capturing = false
    private var buffer = ""

    init(targetTag: String) {
        self.targetTag = targetTag
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if value == nil && localName == targetTag {
            capturing = true
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing {
            buffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if capturing && localName == targetTag {
            value = buffer
            capturing = false
        }
    }
}

private final class ZoneGroupStateParserDelegate: NSObject, XMLParserDelegate {
    var groups: [TopologyGroup] = []
    private var currentCoordinator: String?
    private var currentMembers: [TopologyMember] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "ZoneGroup":
            currentCoordinator = attributeDict["Coordinator"]
            currentMembers = []
        case "ZoneGroupMember":
            guard let uuid = attributeDict["UUID"],
                  let zoneName = attributeDict["ZoneName"],
                  let location = attributeDict["Location"],
                  let ip = SonosXMLParser.extractIP(fromLocation: location) else {
                return
            }
            let invisible = attributeDict["Invisible"] == "1"
            let htMap = attributeDict["HTSatChanMapSet"] ?? ""
            let isHT = !htMap.isEmpty || (attributeDict["HasConfiguredSSID"] != nil && htMap.contains("LF,RF"))
            let hasSub = htMap.contains(":SW")
            if !invisible {
                currentMembers.append(TopologyMember(
                    uuid: uuid,
                    zoneName: zoneName,
                    ip: ip,
                    isInvisible: false,
                    isHomeTheater: isHT,
                    hasBondedSub: hasSub
                ))
            }
        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "ZoneGroup" {
            if let coord = currentCoordinator, !currentMembers.isEmpty {
                // Sort coordinator first, then alphabetical for stable layout
                let sorted = currentMembers.sorted { lhs, rhs in
                    if lhs.uuid == coord { return true }
                    if rhs.uuid == coord { return false }
                    return lhs.zoneName.localizedCaseInsensitiveCompare(rhs.zoneName) == .orderedAscending
                }
                groups.append(TopologyGroup(coordinatorID: coord, members: sorted))
            }
            currentCoordinator = nil
            currentMembers = []
        }
    }
}

private final class DIDLParserDelegate: NSObject, XMLParserDelegate {
    var title = ""
    var artist = ""
    var album = ""
    private var activeElement: String?
    private var buffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "dc:title", "dc:creator", "upnp:album", "r:streamContent":
            activeElement = elementName
            buffer = ""
        default:
            activeElement = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if activeElement != nil {
            buffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard activeElement == elementName else { return }
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "dc:title":
            if title.isEmpty { title = trimmed }
        case "dc:creator":
            if artist.isEmpty { artist = trimmed }
        case "upnp:album":
            if album.isEmpty { album = trimmed }
        case "r:streamContent":
            if title.isEmpty && !trimmed.isEmpty { title = trimmed }
        default:
            break
        }
        activeElement = nil
        buffer = ""
    }
}
