import SwiftUI

/// 标点页：可改输出内容，并选择直接上屏或在候选栏里点选。与 Mac 标点页同一套默认方案。
struct PunctuationSettingsView: View {
    @State private var revision = 0
    @State private var confirmRestore = false

    var body: some View {
        List {
            Section {
                Button("恢复默认", role: .destructive) {
                    confirmRestore = true
                }
            } footer: {
                Text("输出内容和输出方式都会回到与 Mac 相同的半角默认方案。多项用空格分开，例如「% ％ ° ℃」。")
            }

            Section("按键与输出") {
                ForEach(PunctuationPrefs.items, id: \.key) { item in
                    PunctuationKeyRow(item: item)
                }
            }
        }
        .id(revision)
        .navigationTitle("标点符号")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("恢复默认标点？", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) {
                PunctuationPrefs.restoreDefaults()
                revision += 1
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("输出内容和输出方式都会回到半角默认方案。")
        }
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
