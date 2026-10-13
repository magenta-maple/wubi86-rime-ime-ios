import SwiftUI

/// 测试输入框类型（模拟不同宿主输入环境）
private enum TestInputKind: String, CaseIterable, Identifiable {
    case text = "普通文本"
    case password = "密码"
    case number = "数字"
    case phone = "电话"
    case email = "邮箱"
    case url = "网址"
    case name = "姓名"
    case ascii = "ASCII"

    var id: String { rawValue }

    var keyboardType: UIKeyboardType {
        switch self {
        case .text, .password, .name: return .default
        case .number: return .numberPad
        case .phone: return .phonePad
        case .email: return .emailAddress
        case .url: return .URL
        case .ascii: return .asciiCapable
        }
    }

    var textContentType: UITextContentType? {
        switch self {
        case .password: return .password
        case .email: return .emailAddress
        case .url: return .URL
        case .name: return .name
        case .phone: return .telephoneNumber
        default: return nil
        }
    }

    var isSecure: Bool { self == .password }
}

/// 容器 App：输入测试，其余设置按类别收进菜单
struct SetupGuideView: View {
    @State private var testText = ""
    @State private var testKind: TestInputKind = .text
    @FocusState private var isTestFieldFocused: Bool

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                // 顶部：logo + 小字 App 名
                Section {
                    HStack(spacing: 12) {
                        Image("AppLogo")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("玫枫五笔")
                                .font(.title3.weight(.semibold))
                            Text("Rime 五笔输入法")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Picker("输入环境", selection: $testKind) {
                        ForEach(TestInputKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .onChange(of: testKind) { _ in
                        // 切换环境时收起键盘再聚焦，促使系统刷新 textInput traits
                        isTestFieldFocused = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            isTestFieldFocused = true
                        }
                    }

                    Group {
                        if testKind.isSecure {
                            SecureField("在此输入以测试键盘…", text: $testText)
                                .textContentType(testKind.textContentType)
                        } else {
                            TextField("在此输入以测试键盘…", text: $testText, axis: .vertical)
                                .lineLimit(3...6)
                                .keyboardType(testKind.keyboardType)
                                .textContentType(testKind.textContentType)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                    .focused($isTestFieldFocused)

                    Button("清空", role: .destructive) {
                        testText = ""
                    }
                    .disabled(testText.isEmpty)
                } header: {
                    Text("输入测试")
                } footer: {
                    Text("可切换密码 / 数字等环境做回归。点输入框后在系统键盘列表选「玫枫五笔」。")
                }

                // 每个类别一个入口，具体选项进子页
                Section("设置") {
                    NavigationLink {
                        KeyboardEnableSettingsView()
                    } label: {
                        Label("启用键盘", systemImage: "keyboard")
                    }
                    NavigationLink {
                        LookAndFeelSettingsView()
                    } label: {
                        Label("外观与触感", systemImage: "paintpalette")
                    }
                    NavigationLink {
                        InputBehaviorSettingsView()
                    } label: {
                        Label("输入", systemImage: "textformat")
                    }
                    NavigationLink {
                        UserLexiconView()
                    } label: {
                        Label("词库", systemImage: "book")
                    }
                    NavigationLink {
                        ConfigSettingsView()
                    } label: {
                        Label("配置", systemImage: "hammer")
                    }
                    NavigationLink {
                        SchemeSettingsView()
                    } label: {
                        Label("方案", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 键盘上方仅放收起图标，无底板
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        isTestFieldFocused = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.body.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                }
            }
            .onAppear {
                _ = RimeResourceDeployer.syncBundledResourcesIfNeeded()
            }
            // 版本号贴在首页底部正中，输入时让开键盘
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isTestFieldFocused {
                    Text(appVersion)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                }
            }
        }
    }
}

/// 引导添加键盘，并打开系统「设置 › 通用 › 键盘」
private struct KeyboardEnableSettingsView: View {
    @State private var showKeyboardSettingsHelp = false

    var body: some View {
        List {
            Section {
                Label("设置 › 通用 › 键盘 › 键盘 › 添加「玫枫五笔」", systemImage: "keyboard")
                Label("开启「允许完全访问」以使用造词与共享词库", systemImage: "lock.open")
                Button {
                    openSystemKeyboardSettings()
                } label: {
                    Label("打开系统键盘设置", systemImage: "gearshape")
                }
            } footer: {
                Text("应进入系统的「通用 › 键盘」，而不是本 App 的设置页。")
            }
        }
        .navigationTitle("启用键盘")
        .navigationBarTitleDisplayMode(.inline)
        .alert("无法自动跳转", isPresented: $showKeyboardSettingsHelp) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请手动打开：设置 › 通用 › 键盘 › 键盘，然后添加「玫枫五笔」并开启完全访问。")
        }
    }

    /// 跳到系统「通用 › 键盘」。
    /// 不要先试 KEYBOARDS：新系统会打开设置却停在错误页，open 仍返回成功，后面的地址就不再试。
    /// 也不要注册 prefs 为本 App 的 URL Scheme，否则会打开本 App。
    private func openSystemKeyboardSettings() {
        let candidates = [
            "settings-navigation://com.apple.Settings.General/Keyboard",
            "prefs:root=General&path=Keyboard",
            "App-prefs:General&path=Keyboard"
        ].compactMap(URL.init(string:))
        openSequentially(candidates, index: 0)
    }

    private func openSequentially(_ urls: [URL], index: Int) {
        guard index < urls.count else {
            showKeyboardSettingsHelp = true
            return
        }
        UIApplication.shared.open(urls[index], options: [:]) { success in
            if success { return }
            openSequentially(urls, index: index + 1)
        }
    }
}

/// 按键颜色和震动放在同一页
private struct LookAndFeelSettingsView: View {
    @State private var accentHex = KeyboardPrefs.accentColorHex
    @State private var hapticEnabled = KeyboardPrefs.hapticEnabled
    @State private var hapticLevel = KeyboardPrefs.hapticIntensityLevel

    var body: some View {
        List {
            Section {
                AccentPresetRow(hex: $accentHex)
            } header: {
                Text("外观")
            } footer: {
                Text("点色块选用预置，点末尾色盘自定义。")
            }
            .onChange(of: accentHex) { value in
                // 写入 App Group，键盘扩展下次出现时生效
                KeyboardPrefs.accentColorHex = value
            }

            Section {
                Toggle("按键震动", isOn: $hapticEnabled)
                    .onChange(of: hapticEnabled) { value in
                        KeyboardPrefs.hapticEnabled = value
                    }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("震动力度")
                        Spacer()
                        Text(KeyboardPrefs.title(for: hapticLevel))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        Text("极轻")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { Double(hapticLevel) },
                                set: { hapticLevel = Int($0.rounded()) }
                            ),
                            in: 0...Double(KeyboardPrefs.hapticIntensityMaxLevel),
                            step: 1
                        )
                        Text("极重")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!hapticEnabled)
                .onChange(of: hapticLevel) { value in
                    KeyboardPrefs.hapticIntensityLevel = value
                }
            } header: {
                Text("触感")
            } footer: {
                Text("需开启「允许完全访问」后，键盘扩展才能读取颜色和震动。")
            }
        }
        .navigationTitle("外观与触感")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            accentHex = KeyboardPrefs.accentColorHex
            hapticEnabled = KeyboardPrefs.hapticEnabled
            hapticLevel = KeyboardPrefs.hapticIntensityLevel
        }
    }
}

/// 符号页与标点
private struct InputBehaviorSettingsView: View {
    @State private var closeSymbolPage = KeyboardPrefs.closesSymbolPageAfterInput

    var body: some View {
        List {
            Section {
                Toggle("点数字或标点后关闭符号键盘", isOn: $closeSymbolPage)
                    .onChange(of: closeSymbolPage) { value in
                        KeyboardPrefs.closesSymbolPageAfterInput = value
                    }
                NavigationLink("标点符号") {
                    PunctuationSettingsView()
                }
            } footer: {
                Text("开关打开时，在数字或符号键盘上点一个数字、标点或符号就回到字母。数字页上的小数点和冒号仍留在当前页。关闭后留在符号键盘，方便连续输入。标点默认直接上屏。在「标点符号」里可以改某一键的输出，或改成候选列表后空格、点选上屏。多个候选时，点候选栏「排序」拖动调整，只改被拖动那一条的权重，幅度为 5 或 10。")
            }
        }
        .navigationTitle("输入")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 部署和配置文件管理都在这一页，进入时开局域网服务
struct ConfigSettingsView: View {
    @ObservedObject private var server = RimeFileSyncServer.shared
    @State private var copied = false
    @State private var isDeploying = false
    @State private var deployMessage: String?
    @State private var deployFailed = false
    @State private var showDeploySuccess = false
    @State private var deploySuccessToken = 0

    var body: some View {
        List {
            Section {
                Button {
                    runDeploy()
                } label: {
                    HStack(spacing: 8) {
                        if isDeploying {
                            ProgressView()
                            Text("正在部署…")
                        } else {
                            Label("部署当前配置", systemImage: "hammer.fill")
                        }
                        if showDeploySuccess {
                            deploySuccessCheckmark
                        }
                    }
                }
                .disabled(isDeploying)

                if let deployMessage {
                    Text(deployMessage)
                        .font(.footnote)
                        .foregroundStyle(deployFailed ? .red : .secondary)
                }
            } footer: {
                Text("部署后请完全收起键盘再打开一次。若仍无候选，到「方案」里复位原始配置。")
            }

            Section {
                if let err = server.lastError, !err.isEmpty {
                    Text(err).foregroundStyle(.red)
                } else if server.lanIPs.isEmpty {
                    Text("未检测到局域网 IP，请确认已连 Wi‑Fi")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(server.lanIPs, id: \.self) { ip in
                        let url = "http://\(ip):\(server.port)/"
                        VStack(alignment: .leading, spacing: 8) {
                            Text(url)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                            Button {
                                UIPasteboard.general.string = url
                                copied = true
                            } label: {
                                Label(copied ? "已复制" : "复制链接", systemImage: "doc.on.doc")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Button("刷新地址") {
                    server.refreshAddresses()
                    copied = false
                }
            } header: {
                Text("电脑浏览器打开")
            } footer: {
                Text("手机与电脑同一 Wi‑Fi，保持本页打开即可管理配置文件；离开本页服务会关闭。")
            }

            Section("本机目录") {
                Text(RimeFileStore.rootURL.path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("配置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            server.start()
            copied = false
        }
        .onDisappear {
            server.stop()
        }
    }

    // 部署成功对号：iOS 17+ 用 SF bounce，低版本缩放淡入
    @ViewBuilder
    private var deploySuccessCheckmark: some View {
        let mark = Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .font(.body.weight(.semibold))
            .accessibilityLabel("部署成功")
        if #available(iOS 17.0, *) {
            mark.symbolEffect(.bounce, value: deploySuccessToken)
        } else {
            mark
                .transition(.scale.combined(with: .opacity))
        }
    }

    private func runDeploy() {
        isDeploying = true
        deployMessage = nil
        deployFailed = false
        showDeploySuccess = false
        DispatchQueue.global(qos: .userInitiated).async {
            let result = RimeConfigDeploy.deployNow()
            DispatchQueue.main.async {
                isDeploying = false
                switch result {
                case .success:
                    deployFailed = false
                    deployMessage = "部署成功，打开键盘后生效"
                    markDeploySucceeded()
                case .failure(let msg):
                    deployFailed = true
                    deployMessage = msg
                    showDeploySuccess = false
                }
            }
        }
    }

    private func markDeploySucceeded() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) {
            showDeploySuccess = true
            deploySuccessToken += 1
        }
    }
}

/// 方案说明与复位
private struct SchemeSettingsView: View {
    @State private var isResetting = false
    @State private var showResetConfirm = false
    @State private var deployMessage: String?
    @State private var deployFailed = false

    var body: some View {
        List {
            Section {
                Text("Rime · wubi86_jidian（无 Lua）")
                    .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    if isResetting {
                        HStack {
                            ProgressView()
                            Text("正在复位…")
                        }
                    } else {
                        Label("复位原始配置", systemImage: "arrow.counterclockwise")
                    }
                }
                .disabled(isResetting)
                if let deployMessage {
                    Text(deployMessage)
                        .font(.footnote)
                        .foregroundStyle(deployFailed ? .red : .secondary)
                }
            } footer: {
                Text("清空配置目录并恢复 App 内置方案（含用户词模板），然后立即部署。")
            }
        }
        .navigationTitle("方案")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "复位原始配置",
            isPresented: $showResetConfirm,
            titleVisibility: .visible
        ) {
            Button("清空并恢复内置方案", role: .destructive) {
                performFactoryReset()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空当前配置与用户词，恢复 App 内置方案并立即部署。")
        }
    }

    private func performFactoryReset() {
        isResetting = true
        deployMessage = nil
        deployFailed = false
        DispatchQueue.global(qos: .userInitiated).async {
            let result = RimeConfigDeploy.resetToFactory()
            DispatchQueue.main.async {
                isResetting = false
                switch result {
                case .success:
                    deployFailed = false
                    deployMessage = "已复位原始配置并部署，打开键盘即可输入"
                case .failure(let msg):
                    deployFailed = true
                    deployMessage = msg
                }
            }
        }
    }
}

/// 预置色块 + 自定义取色
private struct AccentPresetRow: View {
    @Binding var hex: String

    private let swatch: CGFloat = 28
    private var isCustom: Bool {
        !KeyboardPrefs.accentPresets.contains(hex.uppercased())
    }

    var body: some View {
        // 自适应换行，避免窄屏挤掉自定义取色
        LazyVGrid(columns: [GridItem(.adaptive(minimum: swatch, maximum: swatch), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(KeyboardPrefs.accentPresets, id: \.self) { preset in
                Button {
                    hex = preset
                } label: {
                    Circle()
                        .fill(Color(uiColor: UIColor(rgbHex: preset) ?? .gray))
                        .frame(width: swatch, height: swatch)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(hex == preset ? 0.9 : 0.18), lineWidth: hex == preset ? 2.5 : 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("预置色 #\(preset)")
            }
            // 自定义：系统取色井
            AccentColorWell(hex: $hex)
                .frame(width: swatch, height: swatch)
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(isCustom ? 0.9 : 0), lineWidth: 2.5)
                        .allowsHitTesting(false)
                )
                .accessibilityLabel("自定义颜色")
        }
    }
}

/// iOS 16 兼容的颜色井，写入 6 位 RGB hex
private struct AccentColorWell: UIViewRepresentable {
    @Binding var hex: String

    func makeUIView(context: Context) -> UIColorWell {
        let well = UIColorWell()
        well.supportsAlpha = false
        well.selectedColor = UIColor(rgbHex: hex) ?? KeyboardPrefs.accentColor
        well.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return well
    }

    func updateUIView(_ uiView: UIColorWell, context: Context) {
        let next = UIColor(rgbHex: hex) ?? KeyboardPrefs.accentColor
        if uiView.selectedColor?.rgbHexString != hex {
            uiView.selectedColor = next
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(hex: $hex)
    }

    final class Coordinator: NSObject {
        var hex: Binding<String>
        init(hex: Binding<String>) { self.hex = hex }

        @objc func changed(_ sender: UIColorWell) {
            guard let value = sender.selectedColor?.rgbHexString else { return }
            hex.wrappedValue = value
        }
    }
}

#Preview {
    SetupGuideView()
}

