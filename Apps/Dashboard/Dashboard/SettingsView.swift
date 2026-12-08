import DashboardCore
import SwiftUI

struct SettingsView: View {
    let isFirstRun: Bool
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var serverURL = Credentials.defaultServerURL.absoluteString
    @State private var token = ""
    @State private var errorMessage: String?
    @State private var confirmsSignOut = false

    var body: some View {
        Form {
            Section {
                TextField("https://…", text: $serverURL)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("서버 주소")
            }

            Section {
                SecureField("ADMIN_TOKEN", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("관리자 토큰")
            } footer: {
                Text("서버의 ADMIN_TOKEN 값이에요. 이 기기의 키체인에만 저장돼요.")
            }

            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }

            Section {
                Button(isFirstRun ? "시작하기" : "저장", action: save)
                    .disabled(parsedURL == nil || token.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if !isFirstRun {
                Section {
                    Button("로그아웃", role: .destructive) { confirmsSignOut = true }
                }
            }
        }
        .navigationTitle(isFirstRun ? "등대 연결" : "설정")
        .toolbar {
            if !isFirstRun {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
        }
        .confirmationDialog("토큰과 저장된 내용을 지울까요?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("로그아웃", role: .destructive) {
                session.signOut()
                dismiss()
            }
        }
        .onAppear {
            if let credentials = session.credentials {
                serverURL = credentials.serverURL.absoluteString
                token = credentials.token
            }
        }
    }

    private var parsedURL: URL? {
        guard let url = URL(string: serverURL.trimmingCharacters(in: .whitespaces)),
              url.scheme == "https" || url.scheme == "http", url.host() != nil else { return nil }
        return url
    }

    private func save() {
        guard let url = parsedURL else { return }
        do {
            try session.save(Credentials(serverURL: url, token: token.trimmingCharacters(in: .whitespaces)))
            errorMessage = nil
            if !isFirstRun { dismiss() }
        } catch {
            errorMessage = "키체인에 저장하지 못했어요 (\(error))"
        }
    }
}
