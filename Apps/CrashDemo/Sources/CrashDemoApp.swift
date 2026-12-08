import AppKit
import MetricKit
import SwiftUI

// 등대 데모: 일부러 크래시·멈춤을 내서 SDK → 서버 → 대시보드 흐름을 보여 주는 앱.
// 크래시가 나는 함수는 대시보드에서 알아보기 쉬운 이름으로 만들었다 (서버가 이 이름으로 묶는다, D11).

@main
struct CrashDemoApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup("등대 데모") {
            DemoView()
                .frame(width: 380)
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try Lighthouse.start(.init(endpoint: DemoConfig.server, ingestKey: DemoConfig.ingestKey))
        } catch {
            NSLog("등대 시작 실패: \(error)")
        }
        // 스크립트용: open -a "등대 데모" --args --crash cart|theme|hang (버튼과 같은 코드)
        NSLog("등대 데모: 지난 진단 %d개", MXMetricManager.shared.pastDiagnosticPayloads.count)
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--crash"), i + 1 < args.count {
            let kind = args[i + 1]
            // SDK가 실행 기록을 디스크에 쓸 시간을 준다
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                switch kind {
                case "cart": CartViewModel().removeItem(at: 3)
                case "theme": SettingsLoader().loadTheme()
                case "hang": ImageImporter().importLibrary()
                default: NSLog("모르는 --crash 값: \(kind)")
                }
            }
        }
    }
}

struct DemoView: View {
    @State private var launchCount = UserDefaults.standard.integer(forKey: "launchCount")

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("등대 데모", systemImage: "light.beacon.max")
                .font(.title2.weight(.semibold))
            Text("버튼을 누르면 앱이 바로 꺼져요. 다시 켜면 macOS(MetricKit)가 진단을 넘겨 주고, 등대 SDK가 서버로 보내요.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            GroupBox("크래시") {
                VStack(alignment: .leading, spacing: 8) {
                    Button("장바구니 범위 밖 접근") { CartViewModel().removeItem(at: 3) }
                    Button("설정 파일 강제 언래핑") { SettingsLoader().loadTheme() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox("멈춤") {
                Button("메인 스레드 5초 멈춤") { ImageImporter().importLibrary() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }

            Text("이 앱을 켠 횟수: \(launchCount) · macOS가 넘겨 준 진단: \(MXMetricManager.shared.pastDiagnosticPayloads.count)개")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .onAppear {
            launchCount += 1
            UserDefaults.standard.set(launchCount, forKey: "launchCount")
        }
    }
}

// MARK: - 일부러 망가뜨린 코드

final class CartViewModel {
    private var items = ["사과", "배", "귤"]

    /// 배열 범위 밖 → EXC_BREAKPOINT (Swift 런타임 검사)
    /// `items.remove(at:)`를 쓰면 표준 라이브러리 코드(specialized Array.remove)가 맨 위 프레임이 되어
    /// 묶음 제목이 그 이름이 되므로, 범위 검사가 이 함수 안에서 걸리는 첨자를 쓴다.
    @inline(never)
    func removeItem(at index: Int) {
        let removed = items[index]
        items.removeAll { $0 == removed }
    }
}

struct SettingsLoader {
    /// nil 강제 언래핑 → EXC_BREAKPOINT
    @inline(never)
    func loadTheme() {
        let path = Bundle.main.path(forResource: "theme", ofType: "json")
        let data = FileManager.default.contents(atPath: path!)!
        NSLog("테마 \(data.count)바이트")
    }
}

struct ImageImporter {
    /// 메인 스레드를 5초 붙잡는다 → MetricKit 멈춤(hang) 진단
    @inline(never)
    func importLibrary() {
        let end = Date().addingTimeInterval(5)
        var x = 0.0
        while Date() < end { x += sin(x) + 1 }
        NSLog("가져오기 끝 \(x)")
    }
}
