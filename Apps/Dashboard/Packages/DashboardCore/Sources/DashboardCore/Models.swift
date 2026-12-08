import Foundation

// 화면과 캐시가 쓰는 모델. 생성 코드(LighthouseAPI)의 타입을 그대로 쓰지 않고 옮겨 담는다:
// 명세가 바뀌어도 화면 코드가 덜 흔들리고, 캐시(SwiftData)에 JSON으로 넣기 쉽다.

public struct AppOverview: Codable, Hashable, Sendable, Identifiable {
    public var bundleID: String
    public var name: String
    public var latestVersion: String?
    public var activeInstalls30d: Int
    public var crashesLast24h: Int
    public var crashesLast7d: Int

    public var id: String { bundleID }

    public init(bundleID: String, name: String, latestVersion: String?, activeInstalls30d: Int,
                crashesLast24h: Int, crashesLast7d: Int) {
        self.bundleID = bundleID
        self.name = name
        self.latestVersion = latestVersion
        self.activeInstalls30d = activeInstalls30d
        self.crashesLast24h = crashesLast24h
        self.crashesLast7d = crashesLast7d
    }
}

public struct DailyCount: Codable, Hashable, Sendable, Identifiable {
    /// "2026-12-08" (UTC)
    public var date: String
    public var count: Int
    public var id: String { date }

    public init(date: String, count: Int) {
        self.date = date
        self.count = count
    }

    /// 차트 x축용
    public var day: Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: date)
    }
}

public struct Share: Codable, Hashable, Sendable, Identifiable {
    public var key: String
    public var count: Int
    public var id: String { key }

    public init(key: String, count: Int) {
        self.key = key
        self.count = count
    }
}

public struct AppSummary: Codable, Hashable, Sendable {
    public var bundleID: String
    public var days: Int
    public var dailyActiveInstalls: [DailyCount]
    public var versions: [Share]
    public var osVersions: [Share]
    public var architectures: [Share]
    public var crashFreeInstallRate: Double

    public init(bundleID: String, days: Int, dailyActiveInstalls: [DailyCount], versions: [Share],
                osVersions: [Share], architectures: [Share], crashFreeInstallRate: Double) {
        self.bundleID = bundleID
        self.days = days
        self.dailyActiveInstalls = dailyActiveInstalls
        self.versions = versions
        self.osVersions = osVersions
        self.architectures = architectures
        self.crashFreeInstallRate = crashFreeInstallRate
    }

    /// 기간 중 하루라도 앱을 켠 설치 수 (분포의 합)
    public var activeInstalls: Int { versions.reduce(0) { $0 + $1.count } }
}

public enum CrashKind: String, Codable, Hashable, Sendable {
    case crash
    case hang
}

public enum CrashGroupStatus: String, Codable, Hashable, Sendable, CaseIterable {
    case open
    case resolved
}

public struct CrashGroup: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var bundleID: String
    public var title: String
    public var kind: CrashKind
    public var status: CrashGroupStatus
    public var firstSeenAt: Date
    public var lastSeenAt: Date
    public var occurrences: Int
    public var affectedInstalls: Int
    public var versions: [String]

    public init(id: String, bundleID: String, title: String, kind: CrashKind, status: CrashGroupStatus,
                firstSeenAt: Date, lastSeenAt: Date, occurrences: Int, affectedInstalls: Int, versions: [String]) {
        self.id = id
        self.bundleID = bundleID
        self.title = title
        self.kind = kind
        self.status = status
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.occurrences = occurrences
        self.affectedInstalls = affectedInstalls
        self.versions = versions
    }
}

public struct StackFrame: Codable, Hashable, Sendable {
    public var binary: String
    public var offset: Int
    public var symbol: String?

    public init(binary: String, offset: Int, symbol: String?) {
        self.binary = binary
        self.offset = offset
        self.symbol = symbol
    }

    /// 함수 이름, 없으면 "바이너리 + 0x위치"
    public var displayName: String {
        symbol ?? "\(binary) + 0x\(String(offset, radix: 16))"
    }
}

public struct CrashReportSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var occurredAt: Date
    public var version: String
    public var osVersion: String
    public var architecture: String

    public init(id: String, occurredAt: Date, version: String, osVersion: String, architecture: String) {
        self.id = id
        self.occurredAt = occurredAt
        self.version = version
        self.osVersion = osVersion
        self.architecture = architecture
    }
}

public struct CrashGroupDetail: Codable, Hashable, Sendable {
    public var group: CrashGroup
    public var frames: [StackFrame]
    public var recentReports: [CrashReportSummary]

    public init(group: CrashGroup, frames: [StackFrame], recentReports: [CrashReportSummary]) {
        self.group = group
        self.frames = frames
        self.recentReports = recentReports
    }

    /// 앱 자신의 실행 파일 프레임인지 (함수 이름이 붙은 프레임 = 심볼을 올린 앱 바이너리)
    public func isAppFrame(_ frame: StackFrame) -> Bool {
        frame.symbol != nil
    }
}
