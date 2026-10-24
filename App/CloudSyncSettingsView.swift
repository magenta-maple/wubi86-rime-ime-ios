import SwiftUI

/// API 地址与账号登录（对齐码表助手「同步」配置页）
struct CloudSyncSettingsView: View {
    @State private var baseURL = WubiCloudConfig.baseURL
    @State private var email = WubiCloudConfig.userInfo?.email ?? ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var inlineStatus: String?
    @State private var inlineStatusIsError = false
    @State private var statusAutoClearToken = UUID()
    @State private var avatarURL = ""
    // 用状态驱动登录区，避免退出后仍读到尚未刷新的 UserDefaults。
    @State private var account: WubiCloudUserInfo? = WubiCloudConfig.userInfo

    var body: some View {
        Form {
            Section {
                TextField("https://kylebing.cn/wubi/portal/", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit { persistBaseURL() }
                HStack(alignment: .center, spacing: 12) {
                    Button("保存地址") { saveBaseURL() }
                    inlineStatusLabel
                }
            } header: {
                Text("请求地址")
            } footer: {
                Text("五笔独立服务，默认 https://kylebing.cn/wubi/portal/")
            }

            if let user = account, user.isLoggedIn {
                Section("当前账号") {
                    if let inlineStatus, !inlineStatusIsError {
                        HStack(spacing: 12) {
                            Text(inlineStatus)
                                .font(.footnote)
                                .foregroundStyle(.green)
                            Spacer(minLength: 0)
                        }
                    }
                    HStack(spacing: 12) {
                        CloudAccountAvatar(urlString: avatarURL)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.nickname.isEmpty ? "已登录" : user.nickname)
                                .font(.headline)
                            Text(user.email)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("昵称", value: user.nickname.isEmpty ? "—" : user.nickname)
                    LabeledContent("邮箱", value: user.email)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("JWT")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(user.token)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .textSelection(.enabled)
                    }
                    Button("退出登录", role: .destructive) {
                        WubiCloudConfig.logout()
                        account = nil
                        password = ""
                        avatarURL = ""
                        setInlineStatus("已退出登录", isError: false, autoClearAfter: 5)
                    }
                }
            } else {
                Section {
                    TextField("邮箱", text: $email)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                    HStack(alignment: .center, spacing: 12) {
                        Button {
                            Task { await login() }
                        } label: {
                            if isBusy {
                                HStack {
                                    ProgressView()
                                    Text("登录中…")
                                }
                            } else {
                                Text("登录")
                            }
                        }
                        .disabled(isBusy)
                        inlineStatusLabel
                    }
                } header: {
                    Text("登录")
                } footer: {
                    Text("账号需在浏览器中使用邀请码注册；注册并验证邮箱后，在此登录。")
                }
            }

            Section {
                if let url = WubiCloudConfig.registerURL {
                    Link(destination: url) {
                        Label("在浏览器中使用邀请码注册", systemImage: "safari")
                    }
                }
                if let url = WubiCloudConfig.registerApplyURL {
                    Link(destination: url) {
                        Label("在浏览器中申请注册", systemImage: "envelope")
                    }
                }
            } header: {
                Text("注册账号")
            } footer: {
                Text("付费用户可先提交申请，审核通过后将收到邀请码邮件；已有邀请码可直接打开注册页。")
            }

        }
        .navigationTitle("同步账号")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            reloadAccount()
            Task { await reloadAvatar() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .wubiCloudAccountDidChange)) { _ in
            account = WubiCloudConfig.userInfo
            avatarURL = account?.avatar ?? ""
        }
    }

    // 从本地账号刷新登录区和 Portal 头像路径。
    private func reloadAccount() {
        baseURL = WubiCloudConfig.baseURL
        account = WubiCloudConfig.userInfo
        email = account?.email ?? email
        avatarURL = account?.avatar ?? ""
    }

    // 打开页面时补拉头像，已登录旧会话也能显示。
    private func reloadAvatar() async {
        let url = await WubiCloudAPI.refreshStoredAvatar()
        guard WubiCloudConfig.isLoggedIn, !url.isEmpty else { return }
        avatarURL = url
        if var current = account {
            current.avatar = url
            account = current
        }
    }

    private func persistBaseURL() {
        WubiCloudConfig.baseURL = baseURL
        baseURL = WubiCloudConfig.baseURL
    }

    private func saveBaseURL() {
        persistBaseURL()
        setInlineStatus("已保存请求地址", isError: false, autoClearAfter: 5)
    }

    private func login() async {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mail.isEmpty, !password.isEmpty else {
            setInlineStatus("请填写邮箱和密码", isError: true)
            return
        }
        persistBaseURL()
        isBusy = true
        inlineStatus = nil
        defer { isBusy = false }
        do {
            let info = try await WubiCloudAPI.login(email: mail, password: password, baseURL: baseURL)
            account = info
            password = ""
            avatarURL = info.avatar
            setInlineStatus("登录成功", isError: false, autoClearAfter: 5)
            if avatarURL.isEmpty {
                await reloadAvatar()
            }
            UserDictAutoSync.syncSoon()
        } catch {
            setInlineStatus(error.localizedDescription, isError: true)
        }
    }

    @ViewBuilder
    private var inlineStatusLabel: some View {
        if let inlineStatus {
            Text(inlineStatus)
                .font(.footnote)
                .foregroundStyle(inlineStatusIsError ? .red : .green)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
    }

    private func setInlineStatus(_ message: String, isError: Bool, autoClearAfter: TimeInterval? = nil) {
        inlineStatus = message
        inlineStatusIsError = isError
        guard let seconds = autoClearAfter, !isError else { return }
        let token = UUID()
        statusAutoClearToken = token
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await MainActor.run {
                guard statusAutoClearToken == token, inlineStatus == message, !inlineStatusIsError else { return }
                inlineStatus = nil
            }
        }
    }
}

// 同步账号头像。地址用 Portal 用户信息里的 avatar，展示走七牛 thumbnail_200px。
struct CloudAccountAvatar: View {
    let urlString: String
    var size: CGFloat = 52

    var body: some View {
        Group {
            if let url = CloudAvatarURL.displayURL(from: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var placeholder: some View {
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.secondary)
    }
}

// Portal 用户 avatar 是七牛原图地址。和 portal 管理端一样拼 -thumbnail_200px，并把 http 换成 https。
enum CloudAvatarURL {
    static func displayURL(from stored: String) -> URL? {
        var raw = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("http://") {
            raw = "https://" + raw.dropFirst("http://".count)
        }
        if !raw.contains("thumbnail_") {
            raw += "-thumbnail_200px"
        }
        guard let url = URL(string: raw), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }
}
