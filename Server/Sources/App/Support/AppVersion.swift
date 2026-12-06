/// "1.2.10" 같은 버전 문자열을 자리마다 숫자로 비교한다 ("1.10.0" > "1.9.0").
/// 빠진 자리는 0으로 본다 ("1.2" == "1.2.0").
struct AppVersion: Comparable, Sendable {
    let components: [Int]

    static let zero = AppVersion(components: [0])

    private init(components: [Int]) {
        self.components = components
    }

    /// 숫자와 점으로만 된 버전만 받는다 ("1.0-beta"는 nil).
    init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let n = Int(part), n >= 0 else { return nil }
            numbers.append(n)
        }
        self.components = numbers
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for i in 0..<count {
            let l = i < lhs.components.count ? lhs.components[i] : 0
            let r = i < rhs.components.count ? rhs.components[i] : 0
            if l != r { return l < r }
        }
        return false
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}
