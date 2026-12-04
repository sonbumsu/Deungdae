import Foundation
import Testing
@testable import LighthouseSDK

@Suite("설정 검사")
struct ConfigurationTests {
    func config(_ url: String, key: String = "pk_padmac") -> Lighthouse.Configuration {
        Lighthouse.Configuration(endpoint: URL(string: url)!, ingestKey: key)
    }

    @Test("https 주소와 키가 있으면 통과")
    func valid() throws {
        try config("https://lighthouse.example.com").validate()
    }

    @Test("로컬 개발 서버는 http도 허용", arguments: ["http://localhost:8080", "http://127.0.0.1:8080"])
    func localHTTP(_ url: String) throws {
        try config(url).validate()
    }

    @Test("원격 http 주소는 거부 (키와 기기 정보가 평문으로 오가지 않게)")
    func insecureRemote() {
        #expect(throws: Lighthouse.ConfigurationError.insecureEndpoint) {
            try config("http://lighthouse.example.com").validate()
        }
    }

    @Test("빈 키는 거부", arguments: ["", "   "])
    func emptyKey(_ key: String) {
        #expect(throws: Lighthouse.ConfigurationError.emptyIngestKey) {
            try config("https://lighthouse.example.com", key: key).validate()
        }
    }

    @Test("호스트가 없는 주소는 거부")
    func invalidEndpoint() {
        #expect(throws: Lighthouse.ConfigurationError.invalidEndpoint) {
            try config("lighthouse").validate()
        }
    }
}

@Suite("앱·기기 정보")
struct AppInfoTests {
    @Test("지금 환경을 읽는다")
    func current() {
        let info = AppInfo.current()
        #expect(!info.bundleID.isEmpty)
        #expect(info.platform == .macOS)
        #expect(info.osVersion.split(separator: ".").count == 3)
        #if arch(arm64)
        #expect(info.architecture == .arm64)
        #endif
    }

    @Test("번들 정보가 없어도 기본값으로 채운다")
    func missingBundleInfo() throws {
        let empty = try #require(Bundle(path: NSTemporaryDirectory()))
        let info = AppInfo.current(bundle: empty)
        #expect(info.version == "0")
        #expect(info.build == "0")
    }
}
