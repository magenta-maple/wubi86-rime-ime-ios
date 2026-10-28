import SwiftUI

/// 内联提示所属分区：请求地址与账号各自独立，避免登录结果串到「保存地址」旁边
private enum InlineStatusScope {
    case address
    case account
}

/// API 地址与账号登录（对齐码表助手「同步」配置页）
struct CloudSyncSettingsView: View {
    // 账号数据区的二次确认：删除线上同步数据 / 注销账号
    private enum ConfirmAction: String, Identifiable {
        case clearSync
        case destroyAccount

        var id: String { rawValue }
    }

    @State private var baseURL = WubiCloudConfig.baseURL
    @State private var email = WubiCloudConfig.userInfo?.email ?? ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var inlineStatus: String?
    @State private var inlineStatusIsError = false
    @State private var inlineStatusScope: InlineStatusScope = .address
    @State private var statusAutoClearToken = UUID()
    @State private var avatarURL = ""
    // 当前等待确认的账号数据操作
    @State private var confirmAction: ConfirmAction?
    // 用户在确认框里输入的邮箱，必须与账号邮箱完全一致才允许执行
    @State private var confirmEmail = ""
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
                    inlineStatusLabel(scope: .address)
                }
            } header: {
                Text("请求地址")
            } footer: {
                Text("五笔独立服务，默认 https://kylebing.cn/wubi/portal/")
            }

            if let user = account, user.isLoggedIn {
                Section("当前账号") {
                    inlineStatusLabel(scope: .account)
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
                        setInlineStatus("已退出登录", scope: .account, isError: false, autoClearAfter: 5)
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
                        inlineStatusLabel(scope: .account)
                    }
                } header: {
                    Text("登录")
                } footer: {
                    Text("账号需在浏览器中使用邀请码注册；注册并验证邮箱后，在此登录。")
                }
            }

            if account?.isLoggedIn != true {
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

            // 账号数据：放在注册账号下方；删除云端备份或注销账号，统一走二次确认
            if let user = account, user.isLoggedIn {
                Section {
                    Button("删除线上同步数据", role: .destructive) {
                        confirmAction = .clearSync
                    }
                    .disabled(isBusy)
                    Button("注销账号", role: .destructive) {
                        confirmAction = .destroyAccount
                    }
                    .disabled(isBusy)
                } header: {
                    Text("账号数据")
                } footer: {
                    Text("删除线上同步数据：清空云端备份的个人词库，同步次数归零；本机词库和账号资料不受影响。\n注销账号：永久删除账号及全部线上数据（个人词库备份、本人提交的词条、邀请码、邮箱验证记录、本人提交的注册申请），无法登录也无法恢复；本机词库仍保留在本地。\n两项操作都需要输入完整账号邮箱后才能执行。")
                }
            }

        }
        .navigationTitle("同步账号")
        .navigationBarTitleDisplayMode(.inline)
        // 账号数据操作要求输入完整邮箱后才执行
        .alert(
            confirmAction == .destroyAccount ? "注销账号" : "删除线上同步数据",
            isPresented: Binding(
                get: { confirmAction != nil },
                set: { if !$0 { confirmAction = nil } }
            )
        ) {
            TextField("输入账号邮箱确认", text: $confirmEmail)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
            Button("取消", role: .cancel) { confirmEmail = "" }
            Button(confirmAction == .destroyAccount ? "永久注销" : "删除", role: .destructive) {
                let action = confirmAction
                confirmAction = nil
                Task { await performAccountAction(action) }
            }
        } message: {
            let mail = account?.email ?? ""
            if confirmAction == .clearSync {
                Text("云端备份的个人词库会被删除，本机词库不受影响。\n请输入账号邮箱 \(mail) 以确认。")
            } else if confirmAction == .destroyAccount {
                Text("账号和全部线上数据会被永久删除，无法恢复；本机词库仍保留在本地。\n请输入账号邮箱 \(mail) 以确认。")
            }
        }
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
        setInlineStatus("已保存请求地址", scope: .address, isError: false, autoClearAfter: 5)
    }

    // 校验确认框里输入的邮箱：与当前账号完全一致才执行对应操作
    private func performAccountAction(_ action: ConfirmAction?) async {
        let typed = confirmEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        confirmEmail = ""
        guard let action else { return }
        let expected = (account?.email ?? WubiCloudConfig.userInfo?.email ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !expected.isEmpty, typed == expected else {
            setInlineStatus("邮箱不一致，操作已取消", scope: .account, isError: true)
            return
        }
        switch action {
        case .clearSync: await clearSyncData()
        case .destroyAccount: await destroyAccount()
        }
    }

    // 删除云端个人词库备份，账号保持登录
    private func clearSyncData() async {
        isBusy = true
        defer { isBusy = false }
        setInlineStatus("正在删除线上同步数据…", scope: .account, isError: false)
        do {
            let message = try await WubiCloudAPI.clearSyncData()
            setInlineStatus(message, scope: .account, isError: false, autoClearAfter: 5)
        } catch {
            setInlineStatus(error.localizedDescription, scope: .account, isError: true)
        }
    }

    // 注销账号：服务端删除全部用户数据，成功后清理本地登录态
    private func destroyAccount() async {
        isBusy = true
        defer { isBusy = false }
        setInlineStatus("正在注销…", scope: .account, isError: false)
        do {
            let message = try await WubiCloudAPI.destroyAccount()
            WubiCloudConfig.logout()
            account = nil
            password = ""
            avatarURL = ""
            setInlineStatus(message, scope: .account, isError: false)
        } catch {
            setInlineStatus(error.localizedDescription, scope: .account, isError: true)
        }
    }

    private func login() async {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mail.isEmpty, !password.isEmpty else {
            setInlineStatus("请填写邮箱和密码", scope: .account, isError: true)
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
            setInlineStatus("登录成功", scope: .account, isError: false, autoClearAfter: 5)
            if avatarURL.isEmpty {
                await reloadAvatar()
            }
            UserDictAutoSync.syncSoon()
        } catch {
            setInlineStatus(error.localizedDescription, scope: .account, isError: true)
        }
    }

    @ViewBuilder
    private func inlineStatusLabel(scope: InlineStatusScope) -> some View {
        // 只在本分区的操作后显示，避免登录结果串到地址行
        if let inlineStatus, inlineStatusScope == scope {
            Text(inlineStatus)
                .font(.footnote)
                .foregroundStyle(inlineStatusIsError ? .red : .green)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
    }

    private func setInlineStatus(
        _ message: String,
        scope: InlineStatusScope,
        isError: Bool,
        autoClearAfter: TimeInterval? = nil
    ) {
        inlineStatus = message
        inlineStatusScope = scope
        inlineStatusIsError = isError
        guard let seconds = autoClearAfter, !isError else { return }
        let token = UUID()
        statusAutoClearToken = token
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await MainActor.run {
                guard statusAutoClearToken == token,
                      inlineStatus == message,
                      inlineStatusScope == scope,
                      !inlineStatusIsError else { return }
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
