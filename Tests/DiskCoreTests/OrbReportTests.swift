import Foundation
import Testing

@testable import DiskCore

struct OrbReportTests {
    @Test func matchesOnlyNamedVolumesAndUsesWritableContainerBytes() throws {
        let data = Data(
            """
            {
              "VolumeUsage":{"TotalSize":42,"Items":[
                 {"Name":"empty","UsageData":{"RefCount":0,"Size":0}},
                 {"Name":"unknown","UsageData":{"Size":-1}},
                 {"Name":"example-db","UsageData":{"RefCount":2,"Size":42}}]},
              "ContainerUsage":{"Items":[
                 {"Names":["/worker"],"Image":"app:v2","SizeRw":3,"SizeRootFs":1000,
                  "Mounts":[{"Type":"volume","Name":"example-db"},{"Type":"volume","Name":"example-db"}]},
                 {"Names":["/api"],"State":"running","SizeRw":2,"Mounts":[{"Type":"volume","Name":"example-db"}]},
                 {"Names":["/other"],"SizeRw":1,"Mounts":[{"Type":"bind","Name":"example-db"}]}]}
            }
            """.utf8)
        let groups = try OrbReport.docker(data)
        let volumes = try #require(groups.first)
        #expect(volumes.id == .volumes && volumes.bytes == 42)
        #expect(volumes.items.map(\.name) == ["example-db", "empty", "unknown"])
        #expect(volumes.items[0].detail == "Used by api, worker")
        #expect(volumes.items[1].detail == "No attached container")
        #expect(volumes.items[2].bytes == nil)
        #expect(groups.last?.bytes == 6)
        #expect(groups.last?.items.first?.bytes == 3)
    }

    @Test func keepsEngineTotalsWithoutAddingSharedLayersOrExposingCommands() throws {
        let data = Data(
            """
            {
              "ImageUsage":{"TotalSize":120,"Items":[
                {"Id":"sha256:12345678901234567890","Size":100,"SharedSize":80,"RepoTags":["demo:v1"]},
                {"Id":"sha256:abcdef1234567890","Size":100,"RepoTags":["<none>:<none>"]}]},
              "BuildCacheUsage":{"TotalSize":24,"Items":[
                {"ID":"build1","Type":"regular","Size":34,"Shared":true,"Description":"private command"}]}
            }
            """.utf8)
        let groups = try OrbReport.docker(data)
        #expect(groups.first?.bytes == 120)
        #expect(groups.first?.items.contains { $0.name == "abcdef123456" } == true)
        #expect(groups.last?.bytes == 24)
        #expect(groups.last?.items.first?.detail == "regular · Shared")
    }

    @Test func acceptsOldReportsAndRejectsMissingUsage() throws {
        let data = Data(
            """
            {"LayersSize":113,"Images":[{"Id":"123","Size":155}],
             "Volumes":[{"Name":"unavailable","UsageData":null}],"Containers":[],"BuildCache":[]}
            """.utf8)
        let groups = try OrbReport.docker(data)
        #expect(groups.first?.id == .images && groups.first?.bytes == 113)
        #expect(groups.first { $0.id == .volumes }?.bytes == nil)
        #expect(groups.first { $0.id == .containers }?.bytes == 0)
        #expect(throws: (any Error).self) { try OrbReport.docker(Data("{}".utf8)) }
        #expect(throws: (any Error).self) { try OrbReport.docker(Data("not json".utf8)) }
    }

    @Test func pathsStayWithinTheMountedVolumeDirectory() {
        let base = URL(fileURLWithPath: "/Example/OrbStack", isDirectory: true)
        func path(_ name: String) -> String? {
            OrbItem(name, "", 1, volume: name).folder(on: base)?.path
        }
        #expect(path("preview_db-1.2") == "/Example/OrbStack/docker/volumes/preview_db-1.2")
        for name in ["", ".", "..", "../foo", "dir/name", "/root", "x%2Fy", "a\u{0}b"] {
            #expect(path(name) == nil)
        }
        #expect(OrbItem("image", "", 10).folder(on: base) == nil)
    }

    @Test func linuxDiskLimitIsNotUsage() throws {
        let list = Data(
            """
            [{"builtin":true,"name":"internal"},{"name":"sample","state":"stopped","config":{"disk_limit_bytes":4800}}]
            """.utf8)
        let group = try OrbReport.machines(list)
        #expect(group.id == .machines && group.bytes == nil)
        #expect(group.items.count == 1 && group.items.first?.bytes == nil)
        #expect(group.items.first?.detail == "Stopped")
    }
}
