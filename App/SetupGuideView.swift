import SwiftUI
import UIKit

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

/// 设置侧栏分区（iPad 左菜单 / iPhone 推入子页共用）
private enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case inputTest
    case keyboardEnable
    case lookAndFeel
    case input
    case lexicon
    case accountSync
    case scheme

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inputTest: return "输入测试"
        case .keyboardEnable: return "启用键盘"
        case .lookAndFeel: return "外观触感"
        case .input: return "输入习惯"
        case .lexicon: return "词库管理"
        case .accountSync: return "账户同步"
        case .scheme: return "方案"
        }
    }

    var systemImage: String {
        switch self {
        case .inputTest: return "text.cursor"
        case .keyboardEnable: return "keyboard"
        case .lookAndFeel: return "paintpalette"
        case .input: return "slider.horizontal.3"
        case .lexicon: return "book"
        case .accountSync: return "person.icloud"
        case .scheme: return "square.grid.2x2"
        }
    }
}

/// 容器 App：输入测试，其余设置按类别收进菜单
struct SetupGuideView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    // 非 Optional，避免 List selection / tag 类型对不上导致点了没反应
    @State private var selectedSection: SettingsSection = .inputTest
    // 每次点侧栏递增；详情列用 UIKit popToRoot，因 SwiftUI .id 清不掉分栏里已 push 的子页
    @State private var detailPopToken = UUID()
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var testText = ""
    @State private var testKind: TestInputKind = .text
    @FocusState private var isTestFieldFocused: Bool

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    // iPad / 宽屏用左右分栏；窄屏保持单栏推入
    private var prefersSplitLayout: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        Group {
            if prefersSplitLayout {
                ipadSplitRoot
            } else {
                phoneStackRoot
            }
        }
        .onAppear {
            _ = RimeResourceDeployer.syncBundledResourcesIfNeeded()
        }
    }

    // MARK: - iPad：左菜单 + 右内容（仿系统设置）

    private var ipadSplitRoot: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            // logo / 版本不放进 selection List，否则无 tag 行会干扰选中
            List {
                Section {
                    brandHeader
                        .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(SettingsSection.allCases) { section in
                        // 显式 Button 更新右侧；选中用圆角矩形，不铺满整行直角底
                        Button {
                            // 先换根再 pop，避免子页盖住新分区
                            selectedSection = section
                            detailPopToken = UUID()
                        } label: {
                            Label(section.title, systemImage: section.systemImage)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                                .background {
                                    if selectedSection == section {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Color.accentColor.opacity(0.16))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                } header: {
                    Text("设置")
                }

                Section {
                    Text(appVersion)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("玫枫五笔")
            .navigationBarTitleDisplayMode(.large)
        } detail: {
            // 不要对 NavigationStack 用 .id 整树重建：会弄丢 pop 观察者，且分栏底层栈仍在
            NavigationStack {
                detailContent(for: selectedSection)
                    .toolbar {
                        dismissKeyboardToolbar
                    }
                    // 挂在根页上：token 变化时对分栏 UINavigationController 执行 popToRoot
                    .background(
                        DetailStackPopToRoot(token: detailPopToken)
                            .frame(width: 0, height: 0)
                    )
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    // MARK: - iPhone：单栏列表推入

    private var phoneStackRoot: some View {
        NavigationStack {
            List {
                Section {
                    brandHeader
                        .listRowBackground(Color.clear)
                }

                inputTestSection

                Section("设置") {
                    ForEach(SettingsSection.allCases.filter { $0 != .inputTest }) { section in
                        NavigationLink {
                            detailContent(for: section)
                        } label: {
                            Label(section.title, systemImage: section.systemImage)
                        }
                    }
                }

                Section {
                    Text(appVersion)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                dismissKeyboardToolbar
            }
        }
    }

    // MARK: - 共用区块

    private var brandHeader: some View {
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
    }

    @ToolbarContentBuilder
    private var dismissKeyboardToolbar: some ToolbarContent {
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

    @ViewBuilder
    private func detailContent(for section: SettingsSection) -> some View {
        switch section {
        case .inputTest:
            List {
                inputTestSection
            }
            .navigationTitle("输入测试")
            .navigationBarTitleDisplayMode(.inline)
        case .keyboardEnable:
            KeyboardEnableSettingsView()
        case .lookAndFeel:
            LookAndFeelSettingsView()
        case .input:
            InputBehaviorSettingsView()
        case .lexicon:
            UserLexiconView()
        case .accountSync:
            CloudDictSyncView()
        case .scheme:
            SchemeSettingsView()
        }
    }

    private var inputTestSection: some View {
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
            // iPhone 根列表需要分区标题；iPad 详情页已有 navigationTitle，隐藏重复
            if !prefersSplitLayout {
                Text("输入测试")
            }
        } footer: {
            Text("可切换密码 / 数字等环境做回归。点输入框后在系统键盘列表选「玫枫五笔」。")
        }
    }
}

/// NavigationSplitView 详情列底层是 UINavigationController：侧栏切换时 SwiftUI 只换根，已 push 的子页仍盖着。
/// token 变化时对该导航控制器 popToRoot，右侧立刻回到新分区根页。
private struct DetailStackPopToRoot: UIViewControllerRepresentable {
    let token: UUID

    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.popToRootIfTokenChanged(token)
    }

    final class Controller: UIViewController {
        private var lastToken: UUID?

        func popToRootIfTokenChanged(_ token: UUID) {
            guard lastToken != token else { return }
            lastToken = token
            // 不依赖 lastToken 是否曾赋值：根页随分区切换重建观察者时，仍靠 count>1 判断该不该 pop
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let nav = Self.enclosingNavigationController(from: self) else { return }
                guard nav.viewControllers.count > 1 else { return }
                nav.popToRootViewController(animated: false)
            }
        }

        // 从宿主 VC 向上找分栏详情列的 UINavigationController
        private static func enclosingNavigationController(from vc: UIViewController) -> UINavigationController? {
            if let nav = vc.navigationController { return nav }
            var current: UIViewController? = vc.parent
            while let c = current {
                if let nav = c as? UINavigationController { return nav }
                if let nav = c.navigationController { return nav }
                current = c.parent
            }
            return nil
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

/// 滑杆下方的档位刻度点：让滑杆看起来是分档的，而不是无级调节
private struct SliderTickDots: View {
    /// 档位总数（含两端）
    let count: Int
    /// 当前档位下标，用强调色区分
    let selected: Int
    /// 档位多时只按间隔画主刻度，避免点挤成一排
    private var indexes: [Int] {
        guard count > 11 else { return Array(0..<max(count, 0)) }
        let step = Int((Double(count - 1) / 10).rounded(.up))
        var result = Array(stride(from: 0, to: count, by: step))
        if result.last != count - 1 { result.append(count - 1) }
        return result
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(indexes, id: \.self) { index in
                Circle()
                    .fill(index == selected ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: 4, height: 4)
                if index != indexes.last { Spacer(minLength: 0) }
            }
        }
        // 左右缩进半个滑块半径，和滑杆两端对齐
        .padding(.horizontal, 12)
        .accessibilityHidden(true)
    }
}

/// 按键颜色和震动放在同一页
private struct LookAndFeelSettingsView: View {
    @State private var accentHex = KeyboardPrefs.accentColorHex
    @State private var keySoundEnabled = KeyboardPrefs.keySoundEnabled
    @State private var hapticEnabled = KeyboardPrefs.hapticEnabled
    @State private var hapticLevel = KeyboardPrefs.hapticIntensityLevel
    @State private var pressHoldMillis = KeyboardPrefs.keyPressHoldMillis
    @State private var deleteRepeatLevel = KeyboardPrefs.deleteRepeatLevel
    @State private var hdrKeyPress = KeyboardPrefs.hdrKeyPressEnabled
    @State private var hdrBrightnessLevel = KeyboardPrefs.hdrBrightnessLevel
    @State private var centerCandidates = KeyboardPrefs.centerCandidatesOnWideScreen
    @State private var phoneLayout = KeyboardPrefs.phoneLayout

    var body: some View {
        List {
            if UIDevice.current.userInterfaceIdiom == .phone {
                Section {
                    PhoneLayoutSchemePicker(layout: $phoneLayout)
                } header: {
                    Text("键盘布局")
                } footer: {
                    Text("重新打开键盘后生效。")
                }
            }

            Section {
                Toggle("候选居中显示", isOn: $centerCandidates)
                    .onChange(of: centerCandidates) { value in
                        // 仅影响 iPad 等大宽屏；写入后下次弹出键盘生效
                        KeyboardPrefs.centerCandidatesOnWideScreen = value
                    }
            } header: {
                Text("外观")
            } footer: {
                Text("大宽屏上候选不满一栏时居中显示。")
            }

            Section {
                Toggle("按键音", isOn: $keySoundEnabled)
                    .onChange(of: keySoundEnabled) { value in
                        KeyboardPrefs.keySoundEnabled = value
                        // 打开时试听一下系统按键音
                        if value {
                            KeyboardPrefs.playKeySoundPreview()
                        }
                    }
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
                        VStack(spacing: 5) {
                            Slider(
                                value: Binding(
                                    get: { Double(hapticLevel) },
                                    set: { hapticLevel = Int($0.rounded()) }
                                ),
                                in: 0...Double(KeyboardPrefs.hapticIntensityMaxLevel),
                                step: 1
                            )
                            // 5 个档位，点上刻度避免看起来像无级调节
                            SliderTickDots(count: KeyboardPrefs.hapticIntensityMaxLevel + 1, selected: hapticLevel)
                        }
                        Text("极重")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!hapticEnabled)
                .onChange(of: hapticLevel) { value in
                    KeyboardPrefs.hapticIntensityLevel = value
                    // 拖到哪一档就震一下对应力度，方便当场对比
                    if hapticEnabled {
                        KeyboardPrefs.playHapticPreview(for: value)
                    }
                }
            } header: {
                Text("触感")
            } footer: {
                Text("按键音使用系统键盘自带音效，静音模式下不响。「系统」档接近系统输入法按键震感。需开启「允许完全访问」后，键盘扩展才能读取颜色、按键音和震动。")
            }

            Section {
                AccentPresetRow(hex: $accentHex)
                Toggle("HDR 按下高亮", isOn: $hdrKeyPress)
                    .onChange(of: hdrKeyPress) { value in
                        // 键盘扩展每次按下时读这个开关
                        KeyboardPrefs.hdrKeyPressEnabled = value
                    }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("HDR 亮度")
                        Spacer()
                        Text(KeyboardPrefs.hdrBrightnessTitle(for: hdrBrightnessLevel))
                            .foregroundStyle(.secondary)
                    }
                    // 预览不跟 disabled 走，避免整行降透明度把 EDR 高亮洗掉
                    HDRKeyPressPreview(brightnessLevel: hdrBrightnessLevel, accentHex: accentHex)
                        .frame(height: 52)
                        .padding(.vertical, 2)
                        .opacity(hdrKeyPress ? 1 : 0.45)
                        .allowsHitTesting(false)
                    HStack(spacing: 10) {
                        Text("弱")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        VStack(spacing: 5) {
                            Slider(
                                value: Binding(
                                    get: { Double(hdrBrightnessLevel) },
                                    set: { hdrBrightnessLevel = Int($0.rounded()) }
                                ),
                                in: 0...Double(KeyboardPrefs.hdrBrightnessMaxLevel),
                                step: 1
                            )
                            // 5 个档位，点上刻度避免看起来像无级调节
                            SliderTickDots(count: KeyboardPrefs.hdrBrightnessMaxLevel + 1, selected: hdrBrightnessLevel)
                        }
                        Text("最亮")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .disabled(!hdrKeyPress)
                }
                .onChange(of: hdrBrightnessLevel) { value in
                    // 键盘扩展每次按下时读倍率
                    KeyboardPrefs.hdrBrightnessLevel = value
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("按下态保留时长")
                        Spacer()
                        Text(pressHoldMillis <= 0 ? "关闭" : "\(pressHoldMillis) 毫秒")
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 5) {
                        Slider(
                            value: Binding(
                                get: { Double(pressHoldMillis) },
                                set: { pressHoldMillis = Int($0.rounded()) }
                            ),
                            in: 0...Double(KeyboardPrefs.keyPressHoldMaxMillis),
                            step: 20
                        )
                        // 20 毫秒一档，档位较多，只画主刻度
                        SliderTickDots(
                            count: KeyboardPrefs.keyPressHoldMaxMillis / 20 + 1,
                            selected: pressHoldMillis / 20
                        )
                    }
                }
                .onChange(of: pressHoldMillis) { value in
                    KeyboardPrefs.keyPressHoldMillis = value
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("回删连删速度")
                        Spacer()
                        Text(KeyboardPrefs.deleteRepeatTitle(for: deleteRepeatLevel))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        Text("慢")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        VStack(spacing: 5) {
                            Slider(
                                value: Binding(
                                    get: { Double(deleteRepeatLevel) },
                                    set: { deleteRepeatLevel = Int($0.rounded()) }
                                ),
                                in: 0...Double(KeyboardPrefs.deleteRepeatMaxLevel),
                                step: 1
                            )
                            // 5 个档位，点上刻度避免看起来像无级调节
                            SliderTickDots(count: KeyboardPrefs.deleteRepeatMaxLevel + 1, selected: deleteRepeatLevel)
                        }
                        Text("快")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: deleteRepeatLevel) { value in
                    KeyboardPrefs.deleteRepeatLevel = value
                }
            } header: {
                Text("按键反馈")
            } footer: {
                Text("颜色：点色块选用，点末尾色盘自定义。HDR 高亮：按下时用屏幕扩展亮度，开启后不再显示按键三角；亮度可在弱到最亮间调节，超出屏幕余量时由系统压回；\(hdrSupportHint) 保留时长：抬手后键面维持按下色的时间。回删速度：长按删除键的连删节奏。")
            }
            .onChange(of: accentHex) { value in
                // 写入 App Group，键盘扩展下次出现时生效
                KeyboardPrefs.accentColorHex = value
            }
        }
        .navigationTitle("外观触感")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            accentHex = KeyboardPrefs.accentColorHex
            keySoundEnabled = KeyboardPrefs.keySoundEnabled
            hapticEnabled = KeyboardPrefs.hapticEnabled
            hapticLevel = KeyboardPrefs.hapticIntensityLevel
            pressHoldMillis = KeyboardPrefs.keyPressHoldMillis
            deleteRepeatLevel = KeyboardPrefs.deleteRepeatLevel
            hdrKeyPress = KeyboardPrefs.hdrKeyPressEnabled
            hdrBrightnessLevel = KeyboardPrefs.hdrBrightnessLevel
            centerCandidates = KeyboardPrefs.centerCandidatesOnWideScreen
            phoneLayout = KeyboardPrefs.phoneLayout
        }
    }

    /// HDR 是否可用的一句话提示，拼进按键反馈分组的脚注
    private var hdrSupportHint: String {
        let screen = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen }
            .first
        guard let screen else { return "本机不支持。" }
        // potentialEDRHeadroom 大于 1 表示屏幕能显示超过 SDR 白的亮度
        return screen.potentialEDRHeadroom > 1.01 ? "亮度受限时自动退回普通按下色。" : "本机不支持，打开也不会更亮。"
    }
}

/// 输入习惯：五笔打码、符号键盘行为 + 标点改键（同页展开，不再套一层）
private struct InputBehaviorSettingsView: View {
    @State private var closeSymbolPage = KeyboardPrefs.closesSymbolPageAfterInput
    @State private var autoSelectUniqueFourCode = KeyboardPrefs.autoSelectUniqueFourCode
    @State private var clearEmptyCode = KeyboardPrefs.clearEmptyCode
    @State private var enterClearsCode = KeyboardPrefs.enterClearsCode
    @State private var showCandidateComment = KeyboardPrefs.showCommentInPanel

    var body: some View {
        List {
            Section {
                Toggle("显示候选备注", isOn: $showCandidateComment)
                    .onChange(of: showCandidateComment) { value in
                        KeyboardPrefs.showCommentInPanel = value
                    }
                Toggle("四码唯一上屏", isOn: $autoSelectUniqueFourCode)
                    .onChange(of: autoSelectUniqueFourCode) { value in
                        KeyboardPrefs.autoSelectUniqueFourCode = value
                    }
                Toggle("空码清空", isOn: $clearEmptyCode)
                    .onChange(of: clearEmptyCode) { value in
                        KeyboardPrefs.clearEmptyCode = value
                    }
                Toggle("回车清码", isOn: $enterClearsCode)
                    .onChange(of: enterClearsCode) { value in
                        KeyboardPrefs.enterClearsCode = value
                    }
            } header: {
                Text("五笔打码")
            } footer: {
                Text("单独按 z 可调出上次上屏的字词，空格上屏；后面再打拼音则反查。四码唯一上屏默认开启。空码清空、回车清码默认关闭。")
            }

            Section {
                Toggle("点数字或标点后关闭符号键盘", isOn: $closeSymbolPage)
                    .onChange(of: closeSymbolPage) { value in
                        KeyboardPrefs.closesSymbolPageAfterInput = value
                    }
            } footer: {
                Text("开关打开时，在数字或符号键盘上点一个数字、标点或符号就回到字母。数字页上的小数点和冒号仍留在当前页。关闭后留在符号键盘，方便连续输入。")
            }

            // 标点设置直接铺在本页，无需再点进子页
            PunctuationSettingsSections()
        }
        .navigationTitle("输入习惯")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// WiFi 管理词库文件：部署 + 局域网文件管理，进入时开局域网服务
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
        .navigationTitle("WiFi 管理词库文件")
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
                Text("Rime · wubi86_jidian")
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

/// iPhone 三种键面方案：左键盘缩略图（按键近正方形），右选项
private struct PhoneLayoutSchemePicker: View {
    @Binding var layout: PhoneKeyboardLayout

    var body: some View {
        VStack(spacing: 12) {
            schemeButton(.system, title: "系统式")
            schemeButton(.physical, title: "实体")
            schemeButton(.blackberryQ10, title: "Q10")
        }
        .padding(.vertical, 4)
    }

    private func schemeButton(_ option: PhoneKeyboardLayout, title: String) -> some View {
        let selected = layout == option
        return Button {
            layout = option
            KeyboardPrefs.phoneLayout = option
        } label: {
            HStack(spacing: 12) {
                PhoneLayoutDiagram(layout: option)
                    .aspectRatio(10 / 4.4, contentMode: .fit)
                    .frame(height: 70)
                    .padding(6)
                    .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2)
                    }
                Text(title)
                    .font(.body)
                    .foregroundStyle(selected ? Color.accentColor : .primary)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.35))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityLabel(title)
    }
}

/// 四排迷你键面：系统式半格、实体错位、Q10 十列对齐（含底栏）
private struct PhoneLayoutDiagram: View {
    var layout: PhoneKeyboardLayout

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 1.4
            // 键面按正方形单元来，避免被容器拉成长条
            let unit = min(geo.size.width / 10, (geo.size.height - gap * 3) / 4)
            let rowH = unit
            VStack(spacing: gap) {
                diagramRow(pad: 0, widths: Array(repeating: 1, count: 10), labels: qLabels, specials: [], unit: unit, height: rowH)
                if layout == .blackberryQ10 {
                    diagramRow(
                        pad: 0,
                        widths: Array(repeating: 1, count: 10),
                        labels: q10HomeLabels,
                        specials: [9],
                        unit: unit,
                        height: rowH
                    )
                    diagramRow(
                        pad: 0,
                        widths: Array(repeating: 1, count: 10),
                        labels: q10ZLabels,
                        specials: [0, 8, 9],
                        unit: unit,
                        height: rowH
                    )
                    diagramRow(
                        pad: 1,
                        widths: [1.2, 1.2, 3.2, 1.2, 1.2],
                        labels: ["⇧", "2", "", "sym", "中"],
                        specials: [0, 1, 3, 4],
                        unit: unit,
                        height: rowH
                    )
                } else {
                    let physical = layout == .physical
                    diagramRow(
                        pad: physical ? 0.28 : 0.5,
                        widths: Array(repeating: 1, count: 9),
                        labels: aLabels,
                        specials: [],
                        unit: unit,
                        height: rowH
                    )
                    diagramRow(
                        pad: 0,
                        widths: physical
                            ? [0.87] + Array(repeating: 1, count: 8) + [1.13]
                            : [1.5] + Array(repeating: 1, count: 7) + [1.5],
                        labels: physical ? zPhysicalLabels : zLabels,
                        specials: physical ? [0, 8, 9] : [0, 8],
                        unit: unit,
                        height: rowH
                    )
                    diagramRow(
                        pad: 0,
                        widths: [1.4, 1.1, 5.2, 2.1],
                        labels: ["123", "中", "", "⏎"],
                        specials: [0, 1, 3],
                        unit: unit,
                        height: rowH
                    )
                }
            }
        }
    }

    private var qLabels: [String] { Array("QWERTYUIOP").map(String.init) }
    private var aLabels: [String] { Array("ASDFGHJKL").map(String.init) }
    private var zLabels: [String] { ["⇧"] + Array("ZXCVBNM").map(String.init) + ["⌫"] }
    private var zPhysicalLabels: [String] { ["⇧"] + Array("ZXCVBNM").map(String.init) + ["2", "⌫"] }
    private var q10HomeLabels: [String] { Array("ASDFGHJKL").map(String.init) + ["⌫"] }
    private var q10ZLabels: [String] { ["alt"] + Array("ZXCVBNM").map(String.init) + ["$", "↵"] }

    private func diagramRow(
        pad: CGFloat,
        widths: [CGFloat],
        labels: [String],
        specials: Set<Int>,
        unit: CGFloat,
        height: CGFloat
    ) -> some View {
        HStack(spacing: 0) {
            if pad > 0 {
                Color.clear.frame(width: pad * unit, height: height)
            }
            ForEach(Array(widths.enumerated()), id: \.offset) { index, width in
                let special = specials.contains(index)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(special ? Color.secondary.opacity(0.45) : Color.secondary.opacity(0.22))
                    .overlay {
                        Text(labels.indices.contains(index) ? labels[index] : "")
                            .font(.system(size: special ? 8 : 7, weight: special ? .semibold : .regular))
                            .foregroundStyle(.primary.opacity(0.85))
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                    }
                    .frame(width: max(width * unit - 1.2, 2), height: height)
                    .padding(.horizontal, 0.6)
            }
            Spacer(minLength: 0)
        }
        .frame(height: height)
    }
}

/// HDR 亮度预览：几个普通键 + 一颗按下高亮键
private struct HDRKeyPressPreview: UIViewRepresentable {
    var brightnessLevel: Int
    var accentHex: String

    func makeUIView(context: Context) -> HDRKeyPressPreviewView {
        HDRKeyPressPreviewView()
    }

    func updateUIView(_ uiView: HDRKeyPressPreviewView, context: Context) {
        uiView.apply(
            brightnessLevel: brightnessLevel,
            accent: UIColor(rgbHex: accentHex) ?? KeyboardPrefs.accentColor
        )
    }
}

/// 迷你键行：Q / W(按下) / E / R，按下键走真实 EDR 色
private final class HDRKeyPressPreviewView: UIView {
    private let titles = ["Q", "W", "E", "R"]
    private let pressedIndex = 1
    private let faceViews: [UIView]
    private let labels: [UILabel]
    private var brightnessLevel = KeyboardPrefs.hdrBrightnessDefaultLevel
    private var accent = KeyboardPrefs.accentColor

    override init(frame: CGRect) {
        var faces: [UIView] = []
        var labs: [UILabel] = []
        for title in titles {
            let face = UIView()
            face.layer.cornerRadius = 5.5
            // 圆角靠 mask，避免 clipsToBounds 裁掉 EDR 高光
            face.layer.masksToBounds = true
            face.translatesAutoresizingMaskIntoConstraints = false

            let label = UILabel()
            label.text = title
            label.font = .systemFont(ofSize: 17, weight: .regular)
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            face.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: face.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: face.centerYAnchor),
            ])
            faces.append(face)
            labs.append(label)
        }
        faceViews = faces
        labels = labs
        super.init(frame: frame)
        // 键盘底色一带，键面浮在上面；容器也开 EDR，子层超白才画得出来
        backgroundColor = .secondarySystemFill
        layer.cornerRadius = 10
        clipsToBounds = true
        KeyPressEDR.setExtendedRange(true, on: layer)

        let stack = UIStackView(arrangedSubviews: faceViews)
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshColors()
    }

    func apply(brightnessLevel: Int, accent: UIColor) {
        self.brightnessLevel = brightnessLevel
        self.accent = accent
        refreshColors()
    }

    private func refreshColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let keyFill: UIColor = dark ? .systemGray2 : .systemBackground
        // 无 EDR 时退回与键盘一致的普通按下灰
        let pressedFallback: UIColor = .systemGray3
        let titleColor: UIColor = .label
        let screen = window?.windowScene?.screen ?? UIScreen.main
        KeyPressEDR.setExtendedRange(true, on: layer)

        for (index, face) in faceViews.enumerated() {
            labels[index].textColor = titleColor
            if index == pressedIndex {
                if let hdr = KeyPressEDR.highlightColor(
                    accent: accent,
                    screen: screen,
                    brightnessLevel: brightnessLevel
                ) {
                    // 只写 layer：再设 backgroundColor = nil 会把 EDR 色清掉
                    KeyPressEDR.setExtendedRange(true, on: face.layer)
                    face.layer.backgroundColor = hdr
                } else {
                    KeyPressEDR.setExtendedRange(false, on: face.layer)
                    face.backgroundColor = pressedFallback
                }
            } else {
                KeyPressEDR.setExtendedRange(false, on: face.layer)
                face.backgroundColor = keyFill
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // 进窗后才有 screen，再刷一次 EDR 色
        refreshColors()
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

