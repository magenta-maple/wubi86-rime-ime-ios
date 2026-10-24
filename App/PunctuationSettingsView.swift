import SwiftUI

/// 标点设置区块：嵌进「输入习惯」页 List，不再单独推一层
struct PunctuationSettingsSections: View {
    @State private var revision = 0
    @State private var confirmRestore = false

    @ViewBuilder
    var body: some View {
        Section {
            Button("恢复默认", role: .destructive) {
                confirmRestore = true
            }
        } header: {
            Text("标点符号")
        } footer: {
            Text("输出内容和输出方式都会回到默认：每键直接上屏第一项。引号和单引号第一次出前引号，第二次出后引号。多项用空格分开，例如「% ％ ° ℃」。默认直接上屏；可选候选列表后空格、点选上屏。多个候选时，点候选栏「排序」拖动调整，只改被拖动那一条的权重，幅度为 5 或 10。")
        }
        .confirmationDialog("恢复默认标点？", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) {
                PunctuationPrefs.restoreDefaults()
                revision += 1
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("输出内容和输出方式都会回到默认，每键直接上屏第一项。")
        }

        Section("按键与输出") {
            ForEach(PunctuationPrefs.items, id: \.key) { item in
                PunctuationKeyRow(item: item)
            }
        }
        .id(revision)
    }
}

/// 标点页：可改输出内容，并选择直接上屏或在候选栏里点选。默认全部直接上屏第一项。
struct PunctuationSettingsView: View {
    var body: some View {
        List {
            PunctuationSettingsSections()
        }
        .navigationTitle("标点符号")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PunctuationKeyRow: View {
    let item: PunctuationPrefs.Item
    @State private var draft = ""
    @State private var mode: PunctuationPrefs.Mode = .direct
    @FocusState private var symbolsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(item.key)
                    .font(.system(.body, design: .monospaced).weight(.medium))
                    .frame(width: 28, alignment: .leading)
                TextField("输出，多项用空格分开", text: $draft)
                    .focused($symbolsFocused)
                    .onSubmit { commitSymbols() }
            }
            Picker("方式", selection: $mode) {
                ForEach(PunctuationPrefs.Mode.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { value in
                PunctuationPrefs.setMode(value, for: item.key)
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            draft = PunctuationPrefs.symbols(for: item.key).joined(separator: " ")
            mode = PunctuationPrefs.mode(for: item.key)
        }
        .onChange(of: symbolsFocused) { focused in
            if !focused { commitSymbols() }
        }
    }

    // 结束编辑时落盘；清空则回到该键的默认符号，并把输入框同步成实际结果。
    private func commitSymbols() {
        PunctuationPrefs.setSymbols(PunctuationPrefs.parseSymbols(draft), for: item.key)
        draft = PunctuationPrefs.symbols(for: item.key).joined(separator: " ")
    }
}
