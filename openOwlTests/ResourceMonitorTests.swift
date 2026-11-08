import Darwin
import Foundation
import Testing
@testable import openOwl

@Suite("Resource Monitor")
struct ResourceMonitorTests {
    private let policy = ResourceMonitorPolicy(
        memoryLimitBytes: 8 * 1_073_741_824,
        memoryGrowthLimitBytes: 2 * 1_073_741_824,
        memoryGrowthWindow: 10 * 60,
        cpuLimitPercent: 400,
        cpuConsecutiveSamples: 3,
        alertCooldown: 30 * 60
    )

    @Test func memoryLimit_alertsImmediatelyAndThenCoolsDown() {
        var engine = ResourceAlertEngine(policy: policy)
        let identity = ProcessIdentity(pid: 101, startTime: 1)
        let start = Date(timeIntervalSince1970: 1_000)

        let first = engine.evaluate([
            snapshot(identity: identity, residentGiB: 8, at: start)
        ])
        #expect(first.count == 1)
        #expect(first.first?.kind == .memoryLimit)

        let repeated = engine.evaluate([
            snapshot(identity: identity, residentGiB: 9, at: start.addingTimeInterval(60))
        ])
        #expect(repeated.isEmpty)
    }

    @Test func memoryGrowth_comparesAgainstRecentMinimum() {
        var engine = ResourceAlertEngine(policy: policy)
        let identity = ProcessIdentity(pid: 202, startTime: 2)
        let start = Date(timeIntervalSince1970: 2_000)

        #expect(engine.evaluate([
            snapshot(identity: identity, residentGiB: 1, at: start)
        ]).isEmpty)

        let alerts = engine.evaluate([
            snapshot(
                identity: identity,
                residentGiB: 3,
                at: start.addingTimeInterval(10 * 60)
            )
        ])

        #expect(alerts.count == 1)
        #expect(alerts.first?.kind == .memoryGrowth)
        #expect(alerts.first?.memoryGrowthBytes == 2 * 1_073_741_824)
    }

    @Test func cpuLimit_requiresThreeConsecutiveHighSamples() {
        var engine = ResourceAlertEngine(policy: policy)
        let identity = ProcessIdentity(pid: 303, startTime: 3)
        let start = Date(timeIntervalSince1970: 3_000)
        let cpuPerMinute = UInt64(240 * 1_000_000_000)

        #expect(engine.evaluate([
            snapshot(identity: identity, cpuTimeNanoseconds: 0, at: start)
        ]).isEmpty)
        #expect(engine.evaluate([
            snapshot(
                identity: identity,
                cpuTimeNanoseconds: cpuPerMinute,
                at: start.addingTimeInterval(60)
            )
        ]).isEmpty)
        #expect(engine.evaluate([
            snapshot(
                identity: identity,
                cpuTimeNanoseconds: cpuPerMinute * 2,
                at: start.addingTimeInterval(120)
            )
        ]).isEmpty)

        let alerts = engine.evaluate([
            snapshot(
                identity: identity,
                cpuTimeNanoseconds: cpuPerMinute * 3,
                at: start.addingTimeInterval(180)
            )
        ])

        #expect(alerts.count == 1)
        #expect(alerts.first?.kind == .cpuLimit)
        #expect(Int(alerts.first?.cpuPercent ?? 0) == 400)
    }

    @Test func pidReuse_doesNotInheritPreviousProcessHistory() {
        var engine = ResourceAlertEngine(policy: policy)
        let start = Date(timeIntervalSince1970: 4_000)

        #expect(engine.evaluate([
            snapshot(
                identity: ProcessIdentity(pid: 404, startTime: 10),
                residentGiB: 1,
                at: start
            )
        ]).isEmpty)

        let alerts = engine.evaluate([
            snapshot(
                identity: ProcessIdentity(pid: 404, startTime: 11),
                residentGiB: 3,
                at: start.addingTimeInterval(60)
            )
        ])
        #expect(alerts.isEmpty)
    }

    @Test func samplerCapturesTheCurrentProcess() throws {
        let capturedAt = Date(timeIntervalSince1970: 5_000)
        let snapshots = ProcessResourceSampler().capture(at: capturedAt)
        let current = try #require(
            snapshots.first(where: { $0.identity.pid == getpid() })
        )

        #expect(current.name.isEmpty == false)
        #expect(current.residentBytes > 0)
        #expect(current.capturedAt == capturedAt)
        #expect(current.parentPID == getppid())
    }

    @Test func usageSummary_sumsTheRootAndItsDescendantsOnly() {
        let start = Date(timeIntervalSince1970: 6_000)
        let app = ProcessIdentity(pid: 10, startTime: 1)
        let shell = ProcessIdentity(pid: 11, startTime: 1)
        let tool = ProcessIdentity(pid: 12, startTime: 1)
        let unrelated = ProcessIdentity(pid: 20, startTime: 1)
        func sample(cpuSeconds: UInt64, at date: Date) -> [ProcessResourceSnapshot] {
            [
                snapshot(identity: app, parentPID: 1, residentGiB: 1, cpuTimeNanoseconds: cpuSeconds * 1_000_000_000, at: date),
                snapshot(identity: shell, parentPID: 10, residentGiB: 1, cpuTimeNanoseconds: 0, at: date),
                snapshot(identity: tool, parentPID: 11, residentGiB: 2, cpuTimeNanoseconds: cpuSeconds * 1_000_000_000, at: date),
                snapshot(identity: unrelated, parentPID: 1, residentGiB: 5, cpuTimeNanoseconds: cpuSeconds * 9_000_000_000, at: date),
            ]
        }

        let first = ResourceUsageSummary(rootPID: 10, current: sample(cpuSeconds: 0, at: start), previous: [])
        #expect(first.residentBytes == 4 * 1_073_741_824)
        #expect(first.cpuPercent == nil)
        #expect(first.statusBarText == "CPU — · 4.0 GB")

        // 60s later app and tool each burned 30s of CPU: 60s / 60s = 100%.
        let second = ResourceUsageSummary(
            rootPID: 10,
            current: sample(cpuSeconds: 30, at: start.addingTimeInterval(60)),
            previous: sample(cpuSeconds: 0, at: start)
        )
        #expect(second.cpuPercent == 100)
        #expect(second.statusBarText == "CPU 100% · 4.0 GB")
    }

    @Test func usageSummary_ignoresCPUOfProcessesNewSinceThePreviousSample() {
        let start = Date(timeIntervalSince1970: 7_000)
        let app = ProcessIdentity(pid: 10, startTime: 1)
        let previous = [snapshot(identity: app, parentPID: 1, cpuTimeNanoseconds: 0, at: start)]
        let current = [
            snapshot(identity: app, parentPID: 1, cpuTimeNanoseconds: 6_000_000_000, at: start.addingTimeInterval(60)),
            // PID reuse: same pid as a previous child, different start time.
            snapshot(identity: ProcessIdentity(pid: 11, startTime: 2), parentPID: 10, cpuTimeNanoseconds: 50_000_000_000, at: start.addingTimeInterval(60)),
        ]

        let summary = ResourceUsageSummary(rootPID: 10, current: current, previous: previous)
        #expect(summary.cpuPercent == 10)
        #expect(summary.residentBytes == 2 * 1_073_741_824)
    }

    @Test func usageSummary_roundsCPUAndFormatsMemory() {
        let start = Date(timeIntervalSince1970: 8_000)
        let app = ProcessIdentity(pid: 10, startTime: 1)
        let summary = ResourceUsageSummary(
            rootPID: 10,
            current: [ProcessResourceSnapshot(
                identity: app, parentPID: 1, name: "openOwl",
                residentBytes: 1_503_238_553, cpuTimeNanoseconds: 7_400_000_000,
                capturedAt: start.addingTimeInterval(60)
            )],
            previous: [snapshot(identity: app, parentPID: 1, cpuTimeNanoseconds: 0, at: start)]
        )
        #expect(summary.statusBarText == "CPU 12% · 1.4 GB")
    }

    @Test func samplerConvertsMachAbsoluteTimeToNanoseconds() {
        let timebase = mach_timebase_info_data_t(numer: 125, denom: 3)
        let nanoseconds = ProcessResourceSampler.nanoseconds(
            fromAbsoluteTime: 24_000_000,
            timebase: timebase
        )

        #expect(nanoseconds == 1_000_000_000)
    }

    private func snapshot(
        identity: ProcessIdentity,
        parentPID: pid_t = 1,
        residentGiB: UInt64 = 1,
        cpuTimeNanoseconds: UInt64 = 0,
        at date: Date
    ) -> ProcessResourceSnapshot {
        ProcessResourceSnapshot(
            identity: identity,
            parentPID: parentPID,
            name: "Test Process",
            residentBytes: residentGiB * 1_073_741_824,
            cpuTimeNanoseconds: cpuTimeNanoseconds,
            capturedAt: date
        )
    }
}
