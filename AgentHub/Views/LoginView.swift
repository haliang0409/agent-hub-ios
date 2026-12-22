import SwiftUI

/// Server address + username/password, then the TOTP / recovery code step when the account has 2FA.
struct LoginView: View {
    @Environment(AppModel.self) private var app
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var code = ""
    @State private var ticket: String?
    @State private var error: String?
    @State private var working = false
    @State private var lockedUntil: Date?
    @FocusState private var focus: Field?
    @Namespace private var glass

    enum Field { case server, user, password, code }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                VStack(alignment: .leading, spacing: 18) {
                    Image("LoginMark")
                        .resizable()
                        .frame(width: 72, height: 72)
                        .clipShape(.rect(cornerRadius: 17, style: .continuous))
                        .accessibilityHidden(true)
                    Text(verbatim: "Agent Hub")
                        .font(.largeTitle.bold())
                }
                .padding(.top, 48)

                VStack(spacing: 14) {
                    if let ticket, !ticket.isEmpty {
                        field {
                            TextField("验证码或恢复码", text: $code)
                                .textContentType(.oneTimeCode)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .code)
                                .submitLabel(.go)
                                .onSubmit(submit)
                        }
                    } else {
                        field {
                            TextField("服务器地址", text: $server, prompt: Text(verbatim: "https://agent-hub.example.com"))
                                .keyboardType(.URL)
                                .textContentType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .server)
                                .accessibilityIdentifier("login.server")
                                .submitLabel(.next)
                                .onSubmit { focus = .user }
                        }
                        field {
                            TextField("用户名", text: $username)
                                .textContentType(.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .user)
                                .accessibilityIdentifier("login.username")
                                .submitLabel(.next)
                                .onSubmit { focus = .password }
                        }
                        field {
                            SecureField("密码", text: $password)
                                .textContentType(.password)
                                .focused($focus, equals: .password)
                                .accessibilityIdentifier("login.password")
                                .submitLabel(.go)
                                .onSubmit(submit)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 16) {
                    Button(action: submit) {
                        ZStack {
                            if working { ProgressView().tint(.white) } else { Text("登录").font(.headline) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.extraLarge)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("login.submit")

                    if ticket != nil {
                        Button("返回") { ticket = nil; code = ""; error = nil }
                            .buttonStyle(.borderless)
                            .frame(maxWidth: .infinity)
                    }

                    if let error {
                        Text(verbatim: error)
                            .font(.callout)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let lockedUntil {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            let left = max(0, Int(lockedUntil.timeIntervalSince(ctx.date)))
                            if left > 0 {
                                Text(Duration.seconds(left), format: .time(pattern: .minuteSecond))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .animation(.snappy, value: ticket)
        .onAppear {
            if server.isEmpty { server = app.serverText }
            if username.isEmpty { username = app.username }
            if let b = app.banner, b.isError { error = b.title; app.banner = nil }
            focus = server.isEmpty ? Field.server : (username.isEmpty ? Field.user : Field.password)
        }
    }

    private var canSubmit: Bool {
        if working { return false }
        if let l = lockedUntil, l > .now { return false }
        if ticket != nil { return !code.trimmingCharacters(in: .whitespaces).isEmpty }
        return !server.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty && !password.isEmpty
    }

    /// Plain input on a subtle fill (content layer, not glass).
    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.body)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 18))
    }

    private func submit() {
        guard canSubmit else { return }
        error = nil
        if ticket == nil, !app.setServer(server) { error = String(localized: "服务器地址无效"); return }
        working = true
        let api = app.api
        let user = username.trimmingCharacters(in: .whitespaces)
        let pw = password, c = code.trimmingCharacters(in: .whitespaces), t = ticket
        Task {
            defer { working = false }
            do {
                let outcome: APIClient.LoginOutcome
                if let t {
                    outcome = try await api.loginSecondFactor(ticket: t, code: c)
                } else {
                    outcome = try await api.login(username: user, password: pw)
                }
                switch outcome {
                case .needSecondFactor(let tk):
                    ticket = tk
                    focus = .code
                case .signedIn(let u, let cookie):
                    password = ""; code = ""; ticket = nil
                    await app.didSignIn(user: u, cookie: cookie, username: user)
                }
            } catch APIError.server(let status, let message, let retryAfter, let restart) {
                error = message
                if status == 429, let r = retryAfter { lockedUntil = Date.now.addingTimeInterval(TimeInterval(r)) }
                if restart || (status == 401 && t != nil && message.contains("过期")) { ticket = nil; code = "" } // nolocalize: server wording for an expired ticket
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
