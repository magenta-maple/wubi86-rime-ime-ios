import SwiftUI

/// 内联提示分区：地址 / 登录 / 注册 / 已登录账号操作各自独立展示
private enum InlineStatusScope {
    case address
    case login
    case register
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
    // 内购注册与登录分开填，避免购买过程清掉正在输入的登录密码
    @State private var regNickname = ""
    @State private var regEmail = ""
    @State private var regPassword = ""
    @State private var regPassword2 = ""
    @State private var productPrice = ""
    // 当前设备上这笔买断是否已购（按钮括号显示「已购买」）
    @State private var hasPurchased = false
    @State private var purchasing = false
    @State private var restoring = false
    // 登录时是否申请长期会话，默认开启
    @State private var longLived = true
    @State private var sessions: [WubiCloudAPI.DeviceSession] = []
    @State private var sessionsLoading = false
    @State private var sessionPendingRevoke: WubiCloudAPI.DeviceSession?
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
                        sessions = []
                        setInlineStatus("已退出登录", scope: .account, isError: false, autoClearAfter: 5)
                    }
                }
                sessionsSection
            } else {
                Section {
                    TextField("邮箱", text: $email)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                    Toggle("长期保持登录", isOn: $longLived)
                    Text("开启后此设备保持登录，可在登录后的「登录设备」里退出。关闭后登录会在一段时间后失效。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .center, spacing: 8) {
                        // 文案只改字，不加 ProgressView，避免按钮高度跳动
                        Button {
                            Task { await login() }
                        } label: {
                            Text(isLoggingIn ? "登录中" : "登录")
                                .frame(minWidth: 44, alignment: .leading)
                        }
                        .disabled(isBusy)
                        inlineStatusLabel(scope: .login)
                    }
                } header: {
                    Text("登录")
                } footer: {
                    Text("已有账号在此登录。新的云同步账号请在下方通过 App 内购买开通。")
                }
            }

            if account?.isLoggedIn != true {
                Section {
                    TextField("昵称", text: $regNickname)
                        .textContentType(.nickname)
                    TextField("邮箱", text: $regEmail)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                    SecureField("密码", text: $regPassword)
                        .textContentType(.newPassword)
                    SecureField("再次输入密码", text: $regPassword2)
                        .textContentType(.newPassword)
                    HStack(alignment: .center, spacing: 8) {
                        Button {
                            Task { await buyAndRegister() }
                        } label: {
                            Text(purchasing ? "购买中" : purchaseButtonTitle)
                                .frame(minWidth: 72, alignment: .leading)
                        }
                        .disabled(isBusy)
                        inlineStatusLabel(scope: .register)
                    }
                    Button {
                        Task { await restorePurchase() }
                    } label: {
                        Text(restoreButtonTitle)
                            .frame(minWidth: 72, alignment: .leading)
                    }
                    .disabled(isBusy)
                } header: {
                    Text("注册云同步账号")
                } footer: {
                    // 注释信息一条一行，方便扫读
                    Text("输入法免费，这里的购买只开通云同步账号，由 Apple 收款，买断一次即可。\n一笔购买只能用于注册一个账号，绑定后不可再换绑其它邮箱。\n开通后请查收验证邮件，再在上方登录。\n已经购买过可点恢复购买。\n此账号还可用于登录其它平台的输入法进行同步。")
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
        .alert(
            "退出该设备",
            isPresented: Binding(
                get: { sessionPendingRevoke != nil },
                set: { if !$0 { sessionPendingRevoke = nil } }
            ),
            presenting: sessionPendingRevoke
        ) { item in
            Button("取消", role: .cancel) {}
            Button("退出", role: .destructive) {
                Task { await revokeSession(item) }
            }
        } message: { item in
            Text(item.current == true
                 ? "这是当前设备，退出后需要重新登录。"
                 : "「\(sessionTitle(item))」上的登录会立即失效。")
        }
        .onAppear {
            reloadAccount()
            Task {
                await reloadAvatar()
                await loadSessions()
                await refreshPurchaseStatus()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .wubiCloudAccountDidChange)) { _ in
            account = WubiCloudConfig.userInfo
            avatarURL = account?.avatar ?? ""
            if account?.isLoggedIn != true {
                sessions = []
            }
            Task { await loadSessions() }
        }
    }

    // 已登录时列出仍有效的登录设备，可逐个退出
    @ViewBuilder
    private var sessionsSection: some View {
        Section {
            if sessionsLoading && sessions.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在读取…")
                }
                .foregroundStyle(.secondary)
            } else if sessions.isEmpty {
                Text("暂无登录设备")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sessions) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(sessionTitle(item))
                                .font(.body.weight(.semibold))
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            if item.current == true {
                                sessionChip("本机")
                            }
                            if item.long_lived == true {
                                sessionChip("长期")
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(sessionMetaRows(item).enumerated()), id: \.offset) { _, row in
                                sessionMetaRowView(row)
                            }
                        }
                        Button(item.current == true ? "退出本机" : "退出此设备", role: .destructive) {
                            sessionPendingRevoke = item
                        }
                        .disabled(isBusy)
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("登录设备")
        } footer: {
            Text("可退出仍在登录的设备。退出当前设备会同时退出本机。")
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
            sessions = []
            setInlineStatus(message, scope: .account, isError: false)
        } catch {
            setInlineStatus(error.localizedDescription, scope: .account, isError: true)
        }
    }

    // 登录进行中：按钮显示「登录中」，细节状态在右侧小字
    private var isLoggingIn: Bool {
        isBusy && !purchasing && !restoring && account?.isLoggedIn != true
    }

    private var purchaseButtonTitle: String {
        if hasPurchased {
            return "购买并注册（已购买）"
        }
        return productPrice.isEmpty ? "购买并注册" : "购买并注册（\(productPrice)）"
    }

    // 已拥有买断时标明状态，避免像没买过一样
    private var restoreButtonTitle: String {
        if restoring { return "恢复中" }
        return hasPurchased ? "恢复购买（已购）" : "恢复购买"
    }

    // 刷新价格与是否已购，供按钮括号展示。
    private func refreshPurchaseStatus() async {
        async let price = AppleSyncPurchase.displayPrice()
        async let owned = AppleSyncPurchase.hasEntitlement()
        let (nextPrice, nextOwned) = await (price, owned)
        if productPrice.isEmpty, !nextPrice.isEmpty {
            productPrice = nextPrice
        }
        hasPurchased = nextOwned
    }

    // 先向 Apple 买断，再用签名交易向门户开通账号。
    private func buyAndRegister() async {
        guard let form = registrationForm() else { return }
        persistBaseURL()
        isBusy = true
        purchasing = true
        defer {
            isBusy = false
            purchasing = false
        }
        setInlineStatus("正在向 Apple 购买…", scope: .register, isError: false)
        do {
            let proof = try await AppleSyncPurchase.purchase()
            hasPurchased = true
            try await openAccount(with: proof, form: form)
        } catch let error as AppleSyncPurchase.PurchaseError {
            let cancelled = error == .cancelled
            setInlineStatus(error.localizedDescription, scope: .register, isError: !cancelled, autoClearAfter: cancelled ? 5 : nil)
            await refreshPurchaseStatus()
        } catch {
            setInlineStatus(error.localizedDescription, scope: .register, isError: true)
            await refreshPurchaseStatus()
        }
    }

    // 已买过但没开通成功时，用当前 Apple 账号里的交易继续注册或回到登录。
    private func restorePurchase() async {
        persistBaseURL()
        isBusy = true
        restoring = true
        defer {
            isBusy = false
            restoring = false
        }
        setInlineStatus("正在向 Apple 恢复购买…", scope: .register, isError: false)
        do {
            let proof = try await AppleSyncPurchase.restore()
            hasPurchased = true
            let status = try await WubiCloudAPI.restoreApplePurchase(signedTransaction: proof.jws, baseURL: baseURL)
            if status.bound {
                await proof.finish()
                if !status.email.isEmpty { email = status.email }
                setInlineStatus(status.message, scope: .register, isError: false)
                return
            }
            guard let form = registrationForm() else {
                setInlineStatus("购买有效。请填写昵称、邮箱和密码后，再点一次「恢复购买」完成注册。", scope: .register, isError: false)
                return
            }
            try await openAccount(with: proof, form: form)
        } catch let bound as WubiCloudAPI.AppleIAPBoundError {
            hasPurchased = true
            if !bound.email.isEmpty { email = bound.email }
            setInlineStatus(bound.localizedDescription, scope: .register, isError: true)
        } catch let error as AppleSyncPurchase.PurchaseError {
            let cancelled = error == .cancelled
            setInlineStatus(error.localizedDescription, scope: .register, isError: !cancelled, autoClearAfter: cancelled ? 5 : nil)
            await refreshPurchaseStatus()
        } catch {
            setInlineStatus(error.localizedDescription, scope: .register, isError: true)
            await refreshPurchaseStatus()
        }
    }

    // 校验通过才返回表单，否则直接把原因写到账号区。
    private func registrationForm() -> (nickname: String, email: String, password: String)? {
        let nickname = regNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let mail = regEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if nickname.isEmpty || nickname.count > 20 {
            setInlineStatus("昵称需为 1 到 20 个字", scope: .register, isError: true)
            return nil
        }
        if !mail.contains("@") || !mail.contains(".") || mail.contains(" ") {
            setInlineStatus("请填写有效邮箱", scope: .register, isError: true)
            return nil
        }
        if regPassword.count < 6 || regPassword.count > 72 {
            setInlineStatus("密码需为 6 到 72 位", scope: .register, isError: true)
            return nil
        }
        if regPassword != regPassword2 {
            setInlineStatus("两次密码不一致", scope: .register, isError: true)
            return nil
        }
        return (nickname, mail, regPassword)
    }

    private func openAccount(with proof: AppleSyncPurchase.Proof, form: (nickname: String, email: String, password: String)) async throws {
        setInlineStatus("正在开通账号…", scope: .register, isError: false)
        do {
            let status = try await WubiCloudAPI.registerWithApple(
                email: form.email,
                nickname: form.nickname,
                password: form.password,
                signedTransaction: proof.jws,
                baseURL: baseURL
            )
            await proof.finish()
            email = status.email.isEmpty ? form.email : status.email
            regPassword = ""
            regPassword2 = ""
            setInlineStatus(status.message, scope: .register, isError: false)
        } catch let bound as WubiCloudAPI.AppleIAPBoundError {
            await proof.finish()
            if !bound.email.isEmpty { email = bound.email }
            throw bound
        }
    }

    private func login() async {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mail.isEmpty, !password.isEmpty else {
            setInlineStatus("请填写邮箱和密码", scope: .login, isError: true)
            return
        }
        persistBaseURL()
        isBusy = true
        defer { isBusy = false }
        setInlineStatus("正在登录", scope: .login, isError: false)
        do {
            let info = try await WubiCloudAPI.login(
                email: mail,
                password: password,
                longLived: longLived,
                baseURL: baseURL
            )
            account = info
            password = ""
            avatarURL = info.avatar
            // 登录成功后登录区会收起，提示改到「当前账号」
            setInlineStatus("登录成功", scope: .account, isError: false, autoClearAfter: 5)
            if avatarURL.isEmpty {
                await reloadAvatar()
            }
            UserDictAutoSync.syncSoon()
        } catch {
            setInlineStatus(error.localizedDescription, scope: .login, isError: true)
        }
    }

    // 读取登录设备。未登录时清空列表。
    private func loadSessions() async {
        guard account?.isLoggedIn == true else {
            sessions = []
            sessionsLoading = false
            return
        }
        sessionsLoading = true
        defer { sessionsLoading = false }
        do {
            let list = try await WubiCloudAPI.listSessions()
            guard account?.isLoggedIn == true else { return }
            sessions = list.sorted { ($0.current == true ? 0 : 1) < ($1.current == true ? 0 : 1) }
        } catch {
            guard account?.isLoggedIn == true else { return }
            setInlineStatus(error.localizedDescription, scope: .account, isError: true)
        }
    }

    // 退出一台设备。当前设备退出后同时清掉本机登录态。
    private func revokeSession(_ item: WubiCloudAPI.DeviceSession) async {
        isBusy = true
        defer { isBusy = false }
        setInlineStatus("正在退出该设备…", scope: .account, isError: false)
        do {
            let message = try await WubiCloudAPI.revokeSession(id: item.id)
            if item.current == true {
                WubiCloudConfig.logout()
                account = nil
                password = ""
                avatarURL = ""
                sessions = []
                setInlineStatus(message, scope: .account, isError: false)
            } else {
                sessions.removeAll { $0.id == item.id }
                setInlineStatus(message, scope: .account, isError: false, autoClearAfter: 5)
                await loadSessions()
            }
        } catch {
            setInlineStatus(error.localizedDescription, scope: .account, isError: true)
        }
    }

    private func sessionTitle(_ item: WubiCloudAPI.DeviceSession) -> String {
        let name = item.device_name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        let client = item.client?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !client.isEmpty { return clientLabel(client) }
        return "未知设备"
    }

    private enum SessionMetaRow {
        case text(String)
        case time(label: String, absolute: String, relative: String?)
    }

    private func sessionMetaRows(_ item: WubiCloudAPI.DeviceSession) -> [SessionMetaRow] {
        var rows: [SessionMetaRow] = []
        var platform: [String] = []
        if let client = item.client?.trimmingCharacters(in: .whitespacesAndNewlines), !client.isEmpty {
            let labeled = clientLabel(client)
            if labeled != sessionTitle(item) {
                platform.append(labeled)
            }
        }
        if let ip = item.ip?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty {
            platform.append(ip)
        }
        if !platform.isEmpty {
            rows.append(.text(platform.joined(separator: " · ")))
        }
        if let created = formatSessionTime(item.created_at) {
            rows.append(.time(label: "登录", absolute: created, relative: formatSessionRelative(item.created_at)))
        }
        if let used = formatSessionTime(item.last_used_at) {
            rows.append(.time(label: "最近使用", absolute: used, relative: formatSessionRelative(item.last_used_at)))
        }
        if item.long_lived != true {
            if let exp = formatSessionTime(item.expires_at) {
                rows.append(.time(label: "到期", absolute: exp, relative: nil))
            } else {
                rows.append(.text("会过期"))
            }
        }
        return rows
    }

    @ViewBuilder
    private func sessionMetaRowView(_ row: SessionMetaRow) -> some View {
        switch row {
        case .text(let text):
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .time(let label, let absolute, let relative):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)
                Text(absolute)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let relative, !relative.isEmpty {
                    Text(relative)
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func sessionChip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.12), in: Capsule())
    }

    private func formatSessionTime(_ raw: String?) -> String? {
        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return nil }
        if text.count >= 19,
           text[text.index(text.startIndex, offsetBy: 4)] == "-",
           text[text.index(text.startIndex, offsetBy: 10)] == " " {
            return String(text.prefix(16))
        }
        return text
    }

    private func formatSessionRelative(_ raw: String?) -> String? {
        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return nil }
        guard let date = parseSessionDate(text) else { return text }
        let sec = max(0, Int(Date().timeIntervalSince(date)))
        switch sec {
        case ..<60: return "刚刚"
        case ..<3600: return "\(sec / 60) 分钟前"
        case ..<86_400: return "\(sec / 3600) 小时前"
        default: return "\(sec / 86_400) 天前"
        }
    }

    private func parseSessionDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return ISO8601DateFormatter().date(from: text)
    }

    private func clientLabel(_ client: String) -> String {
        switch client {
        case "wubi86-ios": return "iOS 输入法"
        case "wubi86-macos": return "macOS 输入法"
        case "wubi86-windows": return "Windows 输入法"
        case "wubi86-android": return "Android 输入法"
        case "wubi-dict-editor": return "码表助手"
        case "ios-wubi-manager": return "注册管理"
        default: return client
        }
    }

    @ViewBuilder
    private func inlineStatusLabel(scope: InlineStatusScope) -> some View {
        // 只在对应按钮旁显示，登录与注册互不串位
        if let inlineStatus, inlineStatusScope == scope {
            Text(inlineStatus)
                .font(.footnote)
                .foregroundStyle(inlineStatusIsError ? .red : .green)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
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
