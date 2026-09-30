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

/// 容器 App：引导启用键盘、输入测试、词库管理
struct SetupGuideView: View {
    @State private var testText = ""
    @State private var testKind: TestInputKind = .text
    @FocusState private var isTestFieldFocused: Bool
    @State private var isDeploying = false
    @State private var isResetting = false
    @State private var deployMessage: String?
    @State private var deployFailed = false
    /// 部署成功后在按钮旁显示绿色对号
    @State private var showDeploySuccess = false
    /// 每次成功递增，驱动 SF Symbol bounce
    @State private var deploySuccessToken = 0
    @State private var showResetConfirm = false
    @State private var hapticEnabled = KeyboardPrefs.hapticEnabled
    @State private var hapticLevel = KeyboardPrefs.hapticIntensityLevel
    @State private var accentHex = KeyboardPrefs.accentColorHex
    @State private var showKeyboardSettingsHelp = false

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

                Section("启用键盘") {
                    Label("设置 › 通用 › 键盘 › 键盘 › 添加「玫枫五笔」", systemImage: "keyboard")
                    Label("开启「允许完全访问」以使用造词与共享词库", systemImage: "lock.open")
                    Button {
                        openSystemKeyboardSettings()
                    } label: {
                        Label("打开系统键盘设置", systemImage: "gearshape")
                    }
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
                    VStack(alignment: .leading, spacing: 10) {
                        Text("按键箭头颜色")
                        AccentPresetRow(hex: $accentHex)
                    }
                    .onChange(of: accentHex) { value in
                        // 写入 App Group，键盘扩展下次出现时生效
                        KeyboardPrefs.accentColorHex = value
                    }
                } header: {
                    Text("键盘反馈")
                } footer: {
                    Text("需开启「允许完全访问」后，键盘扩展才能读取此设置。点色块选用预置，点末尾色盘自定义。")
                }

                Section {
                    NavigationLink("标点符号") {
                        PunctuationSettingsView()
                    }
                } header: {
                    Text("输入")
                } footer: {
                    Text("与 Mac 同一套半角标点。直接上屏立刻写入；候选列表出现在键盘候选栏，空格或点选上屏。")
                }

                Section("词库") {
                    NavigationLink("管理用户词") {
                        UserLexiconView()
                    }
                    NavigationLink("云端词库") {
                        CloudDictSyncView()
                    }
                }

                // 部署放最外层，配置文件管理挨着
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
                            // 成功后按钮旁绿色对号（SF 动画）
                            if showDeploySuccess {
                                deploySuccessCheckmark
                            }
                        }
                    }
                    .disabled(isDeploying || isResetting)

                    if let deployMessage {
                        Text(deployMessage)
                            .font(.footnote)
                            .foregroundStyle(deployFailed ? .red : .secondary)
                    }

                    NavigationLink("配置文件管理") {
                        RimeFileSyncView()
                    }
                } header: {
                    Text("配置")
                } footer: {
                    Text("部署后请完全收起键盘再打开一次。若仍无候选，到「方案」里复位原始配置。")
                }

                Section {
                    Text("Rime · wubi86_jidian（无 Lua）")
                        .foregroundStyle(.secondary)
                    Button(role: .destructive) {
                        runFactoryReset()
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
                    .disabled(isDeploying || isResetting)
                } header: {
                    Text("方案")
                } footer: {
                    Text("清空配置目录并恢复 App 内置方案（含用户词模板），然后立即部署。")
                }

                Section("关于") {
                    LabeledContent("版本", value: appVersion)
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
                hapticEnabled = KeyboardPrefs.hapticEnabled
                hapticLevel = KeyboardPrefs.hapticIntensityLevel
            }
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
            .alert("无法自动跳转", isPresented: $showKeyboardSettingsHelp) {
                Button("好", role: .cancel) {}
            } message: {
                Text("请手动打开：设置 › 通用 › 键盘 › 键盘，然后添加「玫枫五笔」并开启完全访问。")
            }
        }
    }

    /// 部署成功对号：iOS 17+ 用 SF bounce，低版本缩放淡入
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

    private func runFactoryReset() {
        showResetConfirm = true
    }

    private func performFactoryReset() {
        isResetting = true
        deployMessage = nil
        deployFailed = false
        showDeploySuccess = false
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

    /// 显示绿色对号并触发 SF / 过渡动画
    private func markDeploySucceeded() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) {
            showDeploySuccess = true
            deploySuccessToken += 1
        }
    }

    /// 跳转系统「设置 › 通用 › 键盘」
    /// 切勿使用裸 `App-prefs:` / `openSettingsURLString`：会进「本 App 设置」页
    private func openSystemKeyboardSettings() {
        let candidates = [
            "App-prefs:root=General&path=Keyboard/KEYBOARDS",
            "App-prefs:General&path=Keyboard/KEYBOARDS",
            "prefs:root=General&path=Keyboard/KEYBOARDS",
            "App-prefs:root=General&path=Keyboard",
            "App-prefs:General&path=Keyboard",
            "prefs:root=General&path=Keyboard",
            "App-prefs:root=General",
            "prefs:root=General"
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

