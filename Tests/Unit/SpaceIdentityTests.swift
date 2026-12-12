import Testing
import Foundation
@testable import SpacesCore

private func live(_ uuid: String, _ disp: String, _ idx: Int, current: Bool = false) -> LiveSpace {
    LiveSpace(uuid: uuid, id: idx, displayUUID: disp, indexOnDisplay: idx, desktopNumber: idx, globalIndex: idx, isCurrent: current, isFullscreen: false)
}

@Suite struct SpaceIdentityTests {
    @Test func exactUUIDMatchKeepsData() {
        let stored = [SpaceRecord(uuid: "A", name: "Mail", lastDisplayUUID: "D1", lastIndexOnDisplay: 1)]
        let r = SpaceIdentity.reconcile(stored: stored, live: [live("A", "D1", 1)])
        #expect(r.records.count == 1 && r.records[0].name == "Mail" && r.rekeyed.isEmpty && r.created.isEmpty)
    }

    @Test func rekeysByDisplayAndIndexAfterRestart() {
        let stored = [SpaceRecord(uuid: "A", name: "Mail", lastDisplayUUID: "D1", lastIndexOnDisplay: 1),
                      SpaceRecord(uuid: "B", name: "Code", lastDisplayUUID: "D1", lastIndexOnDisplay: 2)]
        let r = SpaceIdentity.reconcile(stored: stored, live: [live("X", "D1", 1), live("Y", "D1", 2)])
        #expect(r.rekeyed == ["A": "X", "B": "Y"])
        #expect(r.records.map(\.name) == ["Mail", "Code"])
        #expect(r.records.map(\.uuid) == ["X", "Y"])
    }

    @Test func reorderFollowsUUID() {
        let stored = [SpaceRecord(uuid: "A", name: "Mail", lastDisplayUUID: "D1", lastIndexOnDisplay: 1),
                      SpaceRecord(uuid: "B", name: "Code", lastDisplayUUID: "D1", lastIndexOnDisplay: 2)]
        let r = SpaceIdentity.reconcile(stored: stored, live: [live("B", "D1", 1), live("A", "D1", 2)])
        #expect(r.rekeyed.isEmpty)
        #expect(r.records.first { $0.uuid == "A" }?.lastIndexOnDisplay == 2)
        #expect(r.records.first { $0.uuid == "B" }?.name == "Code")
    }

    @Test func newSpaceGetsDefaultsAndColor() {
        let r = SpaceIdentity.reconcile(stored: [], live: [live("A", "D1", 1), live("B", "D1", 2)])
        #expect(r.created == ["A", "B"])
        #expect(r.records.allSatisfy { !$0.colorHex.isEmpty && $0.name.isEmpty })
        #expect(r.records[0].colorHex != r.records[1].colorHex)
    }

    @Test func disconnectedDisplayKeepsRecords() {
        let stored = [SpaceRecord(uuid: "A", name: "Ext", lastDisplayUUID: "D2", lastIndexOnDisplay: 1),
                      SpaceRecord(uuid: "M", name: "Main", lastDisplayUUID: "D1", lastIndexOnDisplay: 1)]
        let r = SpaceIdentity.reconcile(stored: stored, live: [live("M", "D1", 1)])
        #expect(r.records.count == 2)
        #expect(r.records.contains { $0.uuid == "A" && $0.name == "Ext" })
    }

    @Test func displayUUIDChangedFallsBackToIndex() {
        // Display reconnect with a new display UUID: orphan on vanished display matched by index.
        let stored = [SpaceRecord(uuid: "A", name: "Ext", lastDisplayUUID: "OLD", lastIndexOnDisplay: 1)]
        let r = SpaceIdentity.reconcile(stored: stored, live: [live("Z", "NEW", 1)])
        #expect(r.rekeyed == ["A": "Z"])
        #expect(r.records[0].name == "Ext" && r.records[0].lastDisplayUUID == "NEW")
    }

    @Test func doesNotStealFromLiveDisplay() {
        // Orphan whose display is still live but index taken by a known space must not be grabbed by step 3.
        let stored = [SpaceRecord(uuid: "A", name: "Gone", lastDisplayUUID: "D1", lastIndexOnDisplay: 3),
                      SpaceRecord(uuid: "B", name: "B", lastDisplayUUID: "D1", lastIndexOnDisplay: 1)]
        let r = SpaceIdentity.reconcile(stored: stored, live: [live("B", "D1", 1), live("N", "D2", 3)])
        #expect(r.rekeyed.isEmpty)
        #expect(r.created == ["N"])
    }

    @Test func parseCGS() {
        let cgs: [[String: Any]] = [
            ["Display Identifier": "D2", "Current Space": ["ManagedSpaceID": 20],
             "Spaces": [["ManagedSpaceID": 20, "uuid": "u20", "type": 0]]],
            ["Display Identifier": "D1", "Current Space": ["ManagedSpaceID": 11],
             "Spaces": [["ManagedSpaceID": 10, "uuid": "", "type": 0], ["ManagedSpaceID": 12, "uuid": "fs", "type": 4],
                        ["ManagedSpaceID": 11, "uuid": "u11", "type": 0]]],
        ]
        let d = SpaceIdentity.parse(cgs: cgs, displayOrder: ["D1", "D2"])
        #expect(d.map(\.uuid) == ["D1", "D2"])
        #expect(d[0].spaces.map(\.globalIndex) == [1, 0, 2])
        #expect(d[0].spaces.map(\.desktopNumber) == [1, 0, 2])
        #expect(d[0].spaces[0].uuid == "main-10")
        #expect(d[0].spaces[2].isCurrent && d[0].spaces[1].isFullscreen)
        #expect(d[1].spaces[0].globalIndex == 3)
        // ⌃N numbering follows raw CGS order: D2 came first in CGS
        #expect(d[1].spaces[0].cgsDesktopNumber == 1)
        #expect(d[0].spaces.map(\.cgsDesktopNumber) == [2, 0, 3])
    }

    @Test func naming() {
        let l = live("A", "D", 2)
        #expect(SpaceNaming.displayName(nil, l) == "Desktop 2")
        #expect(SpaceNaming.displayName(SpaceRecord(uuid: "A", name: "Work"), l) == "Work")
    }

    @Test func iconParse() {
        #expect(SpaceIcon.parse("🔥") == .emoji("🔥"))
        #expect(SpaceIcon.parse("sf:star.fill") == .symbol("star.fill"))
        #expect(SpaceIcon.parse("house") == .symbol("house"))
        #expect(SpaceIcon.parse("") == .none)
    }
}

@Suite struct PersistenceTests {
    struct V2: Codable, Equatable { var title: String; var count: Int }

    @Test func roundTripWithVersion() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let s = JSONStore<[SpaceRecord]>(url: url)
        let recs = [SpaceRecord(uuid: "A", name: "Mail", colorHex: "#FF0000", icon: .emoji("📧"))]
        try s.save(recs)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        #expect(raw["schemaVersion"] as? Int == 1)
        let back = try #require(try s.load())
        #expect(back[0].name == "Mail" && back[0].icon == .emoji("📧"))
    }

    @Test func migrationRuns() throws {
        // v1 stored {"name": "x"}; v2 renames to title and adds count
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "data": ["name": "x"]]).write(to: url)
        let s = JSONStore<V2>(url: url, currentVersion: 2, migrations: [1: { d in
            var m = d as! [String: Any]; m["title"] = m.removeValue(forKey: "name"); m["count"] = 0; return m
        }])
        #expect(try s.load() == V2(title: "x", count: 0))
    }

    @Test func newerVersionRejected() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        try JSONSerialization.data(withJSONObject: ["schemaVersion": 9, "data": ["title": "x", "count": 1]]).write(to: url)
        #expect(throws: (any Error).self) { try JSONStore<V2>(url: url).load() }
    }

    @Test func recordDecodesMissingFields() throws {
        let r = try JSONDecoder().decode(SpaceRecord.self, from: Data(#"{"uuid":"A"}"#.utf8))
        #expect(r.name == "" && r.icon == .none && !r.arrangeOnEnter)
    }

    @Test func settingsDecodeMissingFieldsAsDefaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"menuBarStyle":"icon"}"#.utf8))
        #expect(s.menuBarStyle == .icon && s.idleThresholdMinutes == 5 && s.hoverStripEnabled)
    }
}
