import Foundation

/// SDK 진입점. 앱이 켜질 때 한 번 `Lighthouse.start(_:)`를 부른다.
/// (실행 기록 전송·MetricKit 수집·새 버전 확인은 2단계에서 채운다. docs/ROADMAP.md)
public enum Lighthouse {
    public struct Configuration: Sendable, Equatable {
        /// 서버 주소 (예: https://lighthouse.example.com)
        public var endpoint: URL
        /// 앱별 수집용 키 (`X-Lighthouse-Key`). 앱 안에 들어가므로 비밀이 아니다.
        public var ingestKey: String
        /// 사용자가 끌 수 있는 수집 동의. false면 아무것도 보내지 않는다.
        public var isCollectionEnabled: Bool

        public init(endpoint: URL, ingestKey: String, isCollectionEnabled: Bool = true) {
            self.endpoint = endpoint
            self.ingestKey = ingestKey
            self.isCollectionEnabled = isCollectionEnabled
        }

        /// 잘못된 설정을 앱 개발 중에 바로 알 수 있게 검사한다.
        public func validate() throws(ConfigurationError) {
            guard !ingestKey.trimmingCharacters(in: .whitespaces).isEmpty else { throw .emptyIngestKey }
            guard let scheme = endpoint.scheme?.lowercased(), let host = endpoint.host?.lowercased() else {
                throw .invalidEndpoint
            }
            // 키와 기기 정보가 오가므로 https만 허용한다. 로컬 개발 서버만 예외.
            let isLocal = host == "localhost" || host == "127.0.0.1"
            guard scheme == "https" || (scheme == "http" && isLocal) else { throw .insecureEndpoint }
        }
    }

    public enum ConfigurationError: Error, Equatable {
        case emptyIngestKey
        case invalidEndpoint
        case insecureEndpoint
    }

    /// 서버와 주고받는 JSON 규칙 (docs/ARCHITECTURE.md D7): camelCase 키, ISO 8601 시각.
    public static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
