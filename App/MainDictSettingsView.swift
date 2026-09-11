import SwiftUI

/// 主词库与单字码表（自动造词编码依据）
struct MainDictSettingsView: View {
    @State private var dictNames: [String] = []
    @State private var selected: String = WubiDictEncoder.selectedMainDictName
    @State private var statusText = ""
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                Picker("主词库", selection: $selected) {
                    ForEach(dictNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .onChange(of: selected) { newValue in
                    WubiDictEncoder.selectedMainDictName = newValue
                    WubiDictEncoder.clearCache()
                    refreshStatus()
                }
            } footer: {
                Text("用于从单字编码按五笔规则自动生成词组编码（AaAbBaBb / AaBaCaCb / AaBaCaZa）。")
            }

            Section("单字字典") {
                Text(statusText)
                    .foregroundStyle(.secondary)
                Button {
                    rebuild()
                } label: {
                    if isWorking {
                        ProgressView()
                    } else {
                        Text("从主词库生成单字字典")
                    }
                }
                .disabled(isWorking || dictNames.isEmpty)
            }
        }
        .navigationTitle("主词库设置")
        .onAppear {
            _ = RimeResourceDeployer.syncBundledResourcesIfNeeded()
            dictNames = WubiDictEncoder.availableDictFileNames()
            if !dictNames.contains(selected), let first = dictNames.first {
                selected = first
                WubiDictEncoder.selectedMainDictName = first
            }
            refreshStatus()
        }
    }

    private func refreshStatus() {
        let st = WubiDictEncoder.charMapStatus()
        if st.exists {
            let date = st.modified.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) } ?? ""
            statusText = "已生成：\(st.count) 个单字" + (date.isEmpty ? "" : "（\(date)）")
        } else {
            statusText = "尚未生成。请先选择主词库并生成单字字典，否则添加词条无法自动编码。"
        }
    }

    private func rebuild() {
        isWorking = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let count = try WubiDictEncoder.rebuildCharMap()
                DispatchQueue.main.async {
                    isWorking = false
                    statusText = "已生成：\(count) 个单字"
                }
            } catch {
                DispatchQueue.main.async {
                    isWorking = false
                    statusText = "生成失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
