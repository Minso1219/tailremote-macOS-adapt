import Darwin
import Foundation
import XCTest
@testable import TailRemote

final class LANDiscoveryTests: XCTestCase {
    private let record = LANDiscovery.txtRecord(id: "remote", name: "Studio Mac", deviceType: "desktop")

    func testTXTRecordContainsOnlyPublicMetadata() {
        let fields = NetService.dictionary(fromTXTRecord: record).mapValues {
            String(decoding: $0, as: UTF8.self)
        }
        XCTAssertEqual(fields, ["v": "1", "id": "remote", "name": "Studio Mac", "deviceType": "desktop"])
    }

    func testResolutionSelectsEligibleIPv4Addresses() throws {
        let peer = try XCTUnwrap(resolve(["127.0.0.1", "169.254.1.2", "198.18.1.2", "198.19.1.2",
                                          "192.168.1.8", "192.168.1.9"]))
        XCTAssertEqual(peer.id, "lan:remote")
        XCTAssertEqual(peer.name, "Studio Mac")
        XCTAssertEqual(peer.deviceType, "desktop")
        XCTAssertEqual(peer.networkPath, "lan")
        XCTAssertEqual(peer.url?.absoluteString, "http://192.168.1.8:7444")
        XCTAssertEqual(peer.discoveredLANAddresses, ["192.168.1.8", "192.168.1.9"])
        XCTAssertTrue(peer.available)
        XCTAssertFalse(peer.canWake)
        XCTAssertNil(resolve(["127.0.0.1", "169.254.1.2", "198.18.1.2", "198.19.1.2"]))
    }

    func testResolutionRejectsSelfByIDOrAnyLocalAddress() {
        XCTAssertNil(resolve(["192.168.1.8"], localID: "REMOTE"))
        XCTAssertNil(resolve(["192.168.1.8", "192.168.1.9"], localIPs: ["192.168.1.9"]))
    }

    func testResolutionRejectsUnsupportedMetadataAndInvalidPort() {
        let wrongVersion = NetService.data(fromTXTRecord: ["v": Data("2".utf8)])
        XCTAssertNil(resolve(["192.168.1.8"], txt: wrongVersion))
        XCTAssertNil(resolve(["192.168.1.8"], port: 0))
    }

    func testAvailableTailscalePeerWinsByNormalizedNameOrSecondaryLANAddress() throws {
        let lan = try XCTUnwrap(resolve(["192.168.1.8", "192.168.1.9"]))
        let byName = DesktopPeer(id: "by-name", name: "  studio MAC ", available: true)
        let byIP = DesktopPeer(id: "by-ip", name: "Renamed Mac", available: true,
                               lan: [LANInterface(mac: "02:00:00:00:00:01", ip: "192.168.1.9",
                                                  broadcast: "192.168.1.255", subnet: "192.168.1.0/24")])
        XCTAssertEqual(PeerDiscovery.mergePeers(tailscale: [byName], lan: [lan]), [byName])
        XCTAssertEqual(PeerDiscovery.mergePeers(tailscale: [byIP], lan: [lan]), [byIP])
    }

    func testOfflineTailscalePeerDoesNotHideLANPeerAndResultsStaySorted() throws {
        let lan = try XCTUnwrap(resolve(["192.168.1.8"]))
        let offline = DesktopPeer(id: "offline", name: "Studio Mac", available: false)
        let other = DesktopPeer(id: "other", name: "Air", available: true)
        XCTAssertEqual(PeerDiscovery.mergePeers(tailscale: [offline, other], lan: [lan]), [other, lan, offline])
        XCTAssertEqual(PeerDiscovery.mergePeers(tailscale: [], lan: [lan]), [lan])
    }

    private func resolve(
        _ ips: [String], txt: Data? = nil, port: Int = 7444,
        localID: String = "local", localIPs: Set<String> = []
    ) -> DesktopPeer? {
        let addresses = ips.map { ip in
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            XCTAssertEqual(inet_pton(AF_INET, ip, &address.sin_addr), 1)
            return withUnsafeBytes(of: address) { Data($0) }
        }
        return LANDiscovery.peer(txtRecord: txt ?? record, addresses: addresses, port: port,
                                 localHostID: localID, localIPs: localIPs)
    }
}
