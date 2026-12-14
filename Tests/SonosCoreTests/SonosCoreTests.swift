import CoreGraphics
import Foundation
import SonosCore
import Testing

struct SonosCoreTests {
    @Test func parsesZoneGroupStateAndSkipsInvisibleSatellites() {
        let inner = """
        <ZoneGroupState>
          <ZoneGroups>
            <ZoneGroup Coordinator="RINCON_00000000000501400" ID="RINCON_00000000000501400:1">
              <ZoneGroupMember UUID="RINCON_00000000000501400" Location="http://192.0.2.14:1400/xml/device_description.xml" ZoneName="Office" HTSatChanMapSet="RINCON_00000000000501400:LF,RF;RINCON_00000000000601400:SW">
                <Satellite UUID="RINCON_00000000000601400" Location="http://192.0.2.15:1400/xml/device_description.xml" ZoneName="Sub" Invisible="1" />
              </ZoneGroupMember>
            </ZoneGroup>
            <ZoneGroup Coordinator="RINCON_00000000000101400" ID="RINCON_00000000000101400:2">
              <ZoneGroupMember UUID="RINCON_00000000000301400" Location="http://192.0.2.12:1400/xml/device_description.xml" ZoneName="Dining Room" />
              <ZoneGroupMember UUID="RINCON_00000000000101400" Location="http://192.0.2.10:1400/xml/device_description.xml" ZoneName="Living Room" />
              <ZoneGroupMember UUID="RINCON_00000000000201400" Location="http://192.0.2.11:1400/xml/device_description.xml" ZoneName="Kitchen" />
            </ZoneGroup>
          </ZoneGroups>
        </ZoneGroupState>
        """

        let groups = SonosXMLParser.parseZoneGroupStateInner(inner)
        #expect(groups.count == 2)

        let office = groups.first { $0.coordinatorID == "RINCON_00000000000501400" }
        #expect(office?.members.count == 1)
        #expect(office?.members.first?.zoneName == "Office")
        #expect(office?.members.first?.isHomeTheater == true)
        #expect(office?.members.first?.hasBondedSub == true)

        let downstairs = groups.first { $0.coordinatorID == "RINCON_00000000000101400" }
        #expect(downstairs?.members.count == 3)
        // Coordinator sorted first, remaining alphabetical
        #expect(downstairs?.members.map(\.zoneName) == ["Living Room", "Dining Room", "Kitchen"])
    }

    @Test func parsesDIDLLiteNowPlayingAndTVStream() {
        let didl = """
        <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">
          <item id="-1">
            <dc:title>So What</dc:title>
            <dc:creator>Miles Davis</dc:creator>
            <upnp:album>Kind of Blue</upnp:album>
          </item>
        </DIDL-Lite>
        """
        let parsed = SonosXMLParser.parseDIDLLite(didl)
        #expect(parsed.title == "So What")
        #expect(parsed.artist == "Miles Davis")
        #expect(parsed.album == "Kind of Blue")

        let tvSOAP = """
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:GetPositionInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <TrackURI>x-sonos-htastream:RINCON_00000000000401400:spdif</TrackURI>
              <TrackMetaData></TrackMetaData>
            </u:GetPositionInfoResponse>
          </s:Body>
        </s:Envelope>
        """
        let tvNow = SonosXMLParser.parseNowPlaying(fromPositionInfoSOAP: tvSOAP)
        #expect(tvNow.isTVInput == true)
        #expect(tvNow.summaryLine == "TV Audio")
    }

    @Test func parsesHomeTheaterEQResponses() {
        let onSOAP = """
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:GetEQResponse xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">
              <CurrentValue>1</CurrentValue>
            </u:GetEQResponse>
          </s:Body>
        </s:Envelope>
        """
        let offSOAP = """
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:GetEQResponse xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">
              <CurrentValue>0</CurrentValue>
            </u:GetEQResponse>
          </s:Body>
        </s:Envelope>
        """
        let ultraLevelSOAP = """
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:GetEQResponse xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">
              <CurrentValue>3</CurrentValue>
            </u:GetEQResponse>
          </s:Body>
        </s:Envelope>
        """
        #expect(SonosXMLParser.parseEQBool(fromSOAP: onSOAP) == true)
        #expect(SonosXMLParser.parseEQBool(fromSOAP: offSOAP) == false)
        #expect(SonosXMLParser.parseEQBool(fromSOAP: ultraLevelSOAP) == true)
        #expect(SonosXMLParser.parseEQBool(fromSOAP: "<Empty/>") == nil)
    }

    @Test func dragDropGroupingAndUngroupingPlanner() {
        let s1 = SonosSpeaker(id: "A", name: "Living Room", ip: "192.0.2.10", volume: 35)
        let s2 = SonosSpeaker(id: "B", name: "Kitchen", ip: "192.0.2.11", volume: 35)
        let s3 = SonosSpeaker(id: "C", name: "Office", ip: "192.0.2.14", volume: 14)

        let groups = [
            SonosGroup(coordinatorID: "A", members: [s1, s2], transportState: .playing),
            SonosGroup(coordinatorID: "C", members: [s3], transportState: .paused),
        ]

        let frames: [String: CGRect] = [
            "A": CGRect(x: 0, y: 0, width: 312, height: 120),
            "C": CGRect(x: 0, y: 140, width: 312, height: 60),
        ]
        let ungroupRect = CGRect(x: 0, y: 220, width: 312, height: 54)

        // Hovering own group returns nil
        #expect(GroupingPlanner.resolveDropTarget(draggedSpeakerID: "B", point: CGPoint(x: 100, y: 40), groups: groups, groupFrames: frames, ungroupFrame: ungroupRect) == nil)

        // Hovering Office resolves to group C
        let targetC = GroupingPlanner.resolveDropTarget(draggedSpeakerID: "B", point: CGPoint(x: 100, y: 160), groups: groups, groupFrames: frames, ungroupFrame: ungroupRect)
        #expect(targetC == .group(coordinatorID: "C"))

        let joinAction = GroupingPlanner.action(for: "B", droppingOn: targetC, in: groups)
        #expect(joinAction == .join(speakerID: "B", targetCoordinatorID: "C"))

        let afterJoin = GroupingPlanner.applying(joinAction, to: groups)
        #expect(afterJoin.first(where: { $0.coordinatorID == "A" })?.members.map(\.id) == ["A"])
        #expect(afterJoin.first(where: { $0.coordinatorID == "C" })?.members.map(\.id) == ["C", "B"])

        // Hovering ungroup zone for multi-group member resolves to ungroup
        let ungroupTarget = GroupingPlanner.resolveDropTarget(draggedSpeakerID: "B", point: CGPoint(x: 100, y: 240), groups: groups, groupFrames: frames, ungroupFrame: ungroupRect)
        #expect(ungroupTarget == .ungroup)

        let afterUngroup = GroupingPlanner.applying(.ungroup(speakerID: "B"), to: groups)
        #expect(afterUngroup.count == 3)
        #expect(afterUngroup.contains { $0.coordinatorID == "B" && $0.members.count == 1 })

        // Standalone speaker cannot ungroup
        #expect(GroupingPlanner.resolveDropTarget(draggedSpeakerID: "C", point: CGPoint(x: 100, y: 240), groups: groups, groupFrames: frames, ungroupFrame: ungroupRect) == nil)
    }

    // MARK: - Menu panel geometry

    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)

    @Test func panelSitsUnderStatusItemLeftAligned() {
        let item = CGRect(x: 900, y: 949, width: 34, height: 33)
        let frame = MenuPanelGeometry.frame(
            contentSize: CGSize(width: 320, height: 400),
            statusItemFrame: item, screenFrame: screen, visibleFrame: visible
        )
        #expect(frame.minX == 900)
        #expect(frame.maxY == 949 - MenuPanelGeometry.gapBelowMenuBar)
        #expect(frame.height == 400)
    }

    @Test func panelShiftsInwardAtRightScreenEdge() {
        let item = CGRect(x: 1470, y: 949, width: 34, height: 33)
        let frame = MenuPanelGeometry.frame(
            contentSize: CGSize(width: 320, height: 300),
            statusItemFrame: item, screenFrame: screen, visibleFrame: visible
        )
        #expect(frame.maxX == screen.maxX - MenuPanelGeometry.screenMargin)
    }

    @Test func panelHeightIsCappedAboveScreenBottom() {
        let item = CGRect(x: 600, y: 949, width: 34, height: 33)
        let frame = MenuPanelGeometry.frame(
            contentSize: CGSize(width: 320, height: 5000),
            statusItemFrame: item, screenFrame: screen, visibleFrame: visible
        )
        #expect(frame.minY == visible.minY + MenuPanelGeometry.screenMargin)
    }

    @Test func resizeKeepsTopEdgePinnedBothWays() {
        let current = CGRect(x: 600, y: 444, width: 320, height: 500)
        let shrunk = MenuPanelGeometry.resized(current: current, toHeight: 320, visibleFrame: visible)
        #expect(shrunk?.maxY == current.maxY)
        #expect(shrunk?.height == 320)
        let grown = MenuPanelGeometry.resized(current: current, toHeight: 700, visibleFrame: visible)
        #expect(grown?.maxY == current.maxY)
        #expect(grown?.height == 700)
        #expect(MenuPanelGeometry.resized(current: current, toHeight: 500.2, visibleFrame: visible) == nil)
    }

    // MARK: - Updater version & release parsing

    @Test func parsesAndComparesSemanticVersions() {
        #expect(SemanticVersion("v1.2.0") == SemanticVersion(major: 1, minor: 2, patch: 0))
        #expect(SemanticVersion("1.10.0")! > SemanticVersion("1.2.0")!)
        #expect(SemanticVersion("v1.2.1")! > SemanticVersion("v1.2.0")!)
        #expect(SemanticVersion("2.0") == SemanticVersion(major: 2, minor: 0, patch: 0))
        #expect(SemanticVersion("1.2.0-beta.1") == SemanticVersion(major: 1, minor: 2, patch: 0))
        #expect(SemanticVersion("not-a-version") == nil)
    }

    @Test func parsesGitHubReleaseJSONWithDMGAndSHA256() throws {
        let json = """
        {
          "tag_name": "v1.2.0",
          "html_url": "https://github.com/ddinch/sonosbar/releases/tag/v1.2.0",
          "body": "Adds built-in updates.",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "SonosBar.dmg",
              "browser_download_url": "https://github.com/ddinch/sonosbar/releases/download/v1.2.0/SonosBar.dmg",
              "digest": "sha256:c465ea4bdfc783987bb68bdf038f568f4cf7135c24850e5d746ae6128c2e92f3"
            }
          ]
        }
        """
        let release = try GitHubReleaseParser.parse(data: Data(json.utf8))
        #expect(release?.version == SemanticVersion(major: 1, minor: 2, patch: 0))
        #expect(release?.dmgURL?.lastPathComponent == "SonosBar.dmg")
        #expect(release?.dmgSHA256 == "c465ea4bdfc783987bb68bdf038f568f4cf7135c24850e5d746ae6128c2e92f3")
    }
}
