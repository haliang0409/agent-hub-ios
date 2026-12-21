import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmLogout = false
    @State private var changingPassword = false

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器") {
                    Text(verbatim: app.serverURL?.absoluteString ?? "")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                    if app.serverURL?.scheme == "http" {
                        Label("连接未加密", systemImage: "lock.open")
                            .foregroundStyle(.orange)
                    }
                }
                Section("账户") {
                    LabeledContent("用户名") { Text(verbatim: app.user?.username ?? app.username) }
                    LabeledContent("二步验证") {
                        Text(LocalizedStringKey(app.user?.totp == true ? "已开启" : "未开启"))
                    }
                    Button("修改密码") { changingPassword = true }
                }
                Section {
                    Button("通知设置") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                Section {
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                }
                Section {
                    LabeledContent("版本") {
                        Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    }
                }
            }
            .navigationTitle("设置")
            .sheet(isPresented: $changingPassword) {
                ChangePasswordView(forced: false)
            }
            .confirmationDialog("退出登录？", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) { Task { await app.signOut() } }
            }
        }
    }
}

struct ChangePasswordView: View {
    let forced: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var next = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("当前密码", text: $current)
                        .textContentType(.password)
                    SecureField("新密码", text: $next)
                        .textContentType(.newPassword)
                    SecureField("确认新密码", text: $confirm)
                        .textContentType(.newPassword)
                }
                if let error {
                    Section { Text(verbatim: error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("修改密码")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(forced)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if forced {
                        Button("退出登录") { Task { await app.signOut() } }
                    } else {
                        Button(role: .close) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save() } label: {
                        if saving { ProgressView() } else { Text("保存") }
                    }
                    .disabled(current.isEmpty || next.isEmpty || saving)
                }
            }
        }
    }

    private func save() {
        guard next == confirm else { error = String(localized: "两次输入的新密码不一致"); return }
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                try await app.api.changePassword(current: current, next: next)
                app.mustChangePassword = false
                await app.refresh()
                app.startEvents()
                app.toast(String(localized: "密码已修改"))
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
