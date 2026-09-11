import SwiftUI
import UniformTypeIdentifiers

/// 词库首页：可直接添词（选分组）；分组模式点进下一层；非分组直接管词条
struct UserLexiconView: View {
    @State private var document = UserDictDocument.empty
    @State private var showAddGroup = false
    @State private var showAddEntry = false
    @State private var newGroupName = ""
    @State private var newCode = ""
    @State private var newText = ""
    @State private var selectedGroupIndex = 0
    @State private var exportText = ""
    @State private var showExport = false
    @State private var statusMessage: String?
    @State private var encodeHint = ""
    @State private var draggingGroupId: UUID?

    var body: some View {
        List {
            if let statusMessage {
                Section {
                    Text(statusMessage).foregroundStyle(.secondary)
                }
            }
            Section {
                NavigationLink("主词库 / 自动编码") {
                    MainDictSettingsView()
                }
                NavigationLink("云端词库") {
                    CloudDictSyncView()
                }
                Toggle("分组目录", isOn: Binding(
                    get: { document.isGroupMode },
                    set: { setGroupMode($0) }
                ))
            } footer: {
                Text(encodeHint + "\n关闭目录后仍按分组显示标题，保存不会删除 ## 分组行。")
            }

            if document.isGroupMode {
                groupCatalogSection
            } else {
                flatEntriesSection
            }
        }
        .navigationTitle("词库管理")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("导出") {
                    exportText = UserDictWriter.exportText()
                    showExport = true
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("添加", systemImage: "plus") {
                    prepareAddEntry()
                    showAddEntry = true
                }
            }
        }
        .onAppear(perform: reload)
        .sheet(isPresented: $showAddEntry) { addEntrySheet }
        .alert("添加分组", isPresented: $showAddGroup) {
            TextField("分组名（可空）", text: $newGroupName)
            Button("取消", role: .cancel) {}
            Button("创建") { createGroup() }
        } message: {
            Text("空名称会显示为「- 未命名 -」。")
        }
        .sheet(isPresented: $showExport) {
            NavigationStack {
                TextEditor(text: $exportText)
                    .padding()
                    .navigationTitle("导出 / 导入")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showExport = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("写回") {
                                do {
                                    try UserDictWriter.importText(exportText)
                                    reload()
                                    statusMessage = "已导入，打开键盘后将重新部署"
                                    showExport = false
                                } catch {
                                    statusMessage = "导入失败：\(error.localizedDescription)"
                                }
                            }
                        }
                    }
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var groupCatalogSection: some View {
        Section {
            ForEach(Array(document.groups.enumerated()), id: \.element.id) { index, group in
                HStack(spacing: 12) {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 36)
                        .contentShape(Rectangle())
                        .onDrag {
                            draggingGroupId = group.id
                            return NSItemProvider(object: group.id.uuidString as NSString)
                        }

                    NavigationLink {
                        UserDictGroupDetailView(groupIndex: index) {
                            reload()
                        }
                    } label: {
                        HStack {
                            Text(group.displayName)
                            if group.isEmpty {
                                Text("空")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.15))
                                    .clipShape(Capsule())
                            }
                            Spacer()
                            Text("\(group.entries.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDrop(
                    of: [UTType.text],
                    delegate: GroupReorderDropDelegate(
                        targetId: group.id,
                        groups: $document.groups,
                        draggingId: $draggingGroupId,
                        onReorder: { persistOrder() }
                    )
                )
            }
            .onDelete(perform: deleteGroups)

            Button("添加分组") {
                newGroupName = ""
                showAddGroup = true
            }
        } header: {
            Text("分组（\(document.groups.count)）· 词条 \(document.entryCount)")
        } footer: {
            Text("点右上角添加词条并选择分组；点击分组进入管理；长按 ≡ 拖动排序。")
        }
    }

    @ViewBuilder
    private var flatEntriesSection: some View {
        // 有分组信息时：分组标题显示在词条上方（与码表 ## 行对应），不抹掉分组
        if document.shouldPreserveGroupHeaders {
            ForEach(Array(document.groups.enumerated()), id: \.element.id) { groupIndex, group in
                Section {
                    if group.entries.isEmpty {
                        Text("（空分组）").foregroundStyle(.tertiary)
                    } else {
                        ForEach(Array(group.entries.enumerated()), id: \.element.id) { _, entry in
                            HStack {
                                Text(entry.text)
                                Spacer()
                                Text(entry.code)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { offsets in
                            deleteEntries(inGroup: groupIndex, at: offsets)
                        }
                    }
                } header: {
                    Text(group.displayName)
                }
            }
        } else {
            Section("用户词（\(document.entryCount)）") {
                let entries = document.allEntries
                if entries.isEmpty {
                    Text("暂无词条，点右上角添加").foregroundStyle(.tertiary)
                } else {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { _, entry in
                        HStack {
                            Text(entry.text)
                            Spacer()
                            Text(entry.code)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete(perform: deleteFlatEntries)
                }
            }
        }
    }

    // MARK: - Add sheet

    private var addEntrySheet: some View {
        NavigationStack {
            Form {
                // 有分组信息时始终可选目标组，避免保存时丢掉 ##
                if document.shouldPreserveGroupHeaders {
                    Picker("保存到分组", selection: $selectedGroupIndex) {
                        ForEach(Array(document.groups.enumerated()), id: \.element.id) { idx, g in
                            Text(g.displayName).tag(idx)
                        }
                    }
                } else {
                    LabeledContent("保存到", value: "用户词库（非分组）")
                }
                TextField("词条", text: $newText)
                    .onChange(of: newText) { value in
                        let word = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        newCode = WubiDictEncoder.encode(word: word)
                    }
                TextField("编码（可改）", text: $newCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                if newCode.isEmpty, !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let hans = WubiDictEncoder.chineseCharacters(in: newText)
                    Text(hans.isEmpty
                         ? "词条中没有汉字，无法自动编码，请手动填写。"
                         : "无法自动编码：请先生成单字字典，或手动填写编码。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加词条")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAddEntry = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveEntryFromHome() }
                }
            }
        }
    }

    // MARK: - Actions

    private func reload() {
        _ = RimeResourceDeployer.syncBundledResourcesIfNeeded()
        document = UserDictWriter.loadActiveDocument()
        if selectedGroupIndex >= document.groups.count {
            selectedGroupIndex = max(0, document.groups.count - 1)
        }
        let st = WubiDictEncoder.charMapStatus()
        encodeHint = st.exists
            ? "单字字典已就绪（\(st.count) 字）。可在本页直接添加词条。"
            : "单字字典未生成，添加词条需手动填编码。"
    }

    private func prepareAddEntry() {
        newText = ""
        newCode = ""
        if document.groups.isEmpty {
            document.groups = [UserDictGroup(name: "")]
        }
        selectedGroupIndex = min(selectedGroupIndex, max(0, document.groups.count - 1))
    }

    private func setGroupMode(_ enabled: Bool) {
        var doc = document
        doc.isGroupMode = enabled
        if enabled, doc.groups.isEmpty {
            doc.groups = [UserDictGroup(name: "")]
        }
        // 关闭「分组模式」只改目录/列表界面，绝不合并组、不删 ## 行
        do {
            try UserDictWriter.saveActiveDocument(doc)
            reload()
            statusMessage = enabled
                ? "已切换为分组目录"
                : "已切换为词条列表（分组标题仍保留在词条上方）"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func persistOrder() {
        do {
            try UserDictWriter.saveActiveDocument(document)
            statusMessage = "分组顺序已保存"
        } catch {
            statusMessage = error.localizedDescription
            reload()
        }
    }

    private func createGroup() {
        var doc = document
        var group = doc.insertEmptyGroup(before: doc.groups.count)
        group.name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = doc.groups.firstIndex(where: { $0.id == group.id }) {
            doc.groups[idx] = group
        }
        doc.isGroupMode = true
        do {
            try UserDictWriter.saveActiveDocument(doc)
            reload()
            statusMessage = "已添加分组「\(group.displayName)」"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func deleteGroups(at offsets: IndexSet) {
        var doc = document
        doc.groups.remove(atOffsets: offsets)
        if doc.groups.isEmpty {
            doc.groups = [UserDictGroup(name: "")]
        }
        do {
            try UserDictWriter.saveActiveDocument(doc)
            reload()
        } catch {
            statusMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    private func deleteFlatEntries(at offsets: IndexSet) {
        var doc = document
        guard !doc.groups.isEmpty else { return }
        doc.groups[0].entries.remove(atOffsets: offsets)
        do {
            try UserDictWriter.saveActiveDocument(doc)
            reload()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    // 按组分段列表里删除词条：保留空分组与 ## 行
    private func deleteEntries(inGroup groupIndex: Int, at offsets: IndexSet) {
        var doc = document
        guard doc.groups.indices.contains(groupIndex) else { return }
        doc.groups[groupIndex].entries.remove(atOffsets: offsets)
        do {
            try UserDictWriter.saveActiveDocument(doc)
            reload()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func saveEntryFromHome() {
        let code = newCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, !text.isEmpty else { return }
        let index = document.shouldPreserveGroupHeaders ? selectedGroupIndex : 0
        do {
            try UserDictWriter.addEntry(UserDictEntry(code: code, text: text), toGroupIndex: index)
            newCode = ""; newText = ""
            showAddEntry = false
            reload()
            let groupHint: String
            if document.shouldPreserveGroupHeaders,
               document.groups.indices.contains(index) {
                groupHint = "（\(document.groups[index].displayName)）"
            } else {
                groupHint = ""
            }
            statusMessage = "已保存\(groupHint)。回到键盘后会自动部署"
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }
}

/// 拖到目标行时实时重排，松手后落盘
private struct GroupReorderDropDelegate: DropDelegate {
    let targetId: UUID
    @Binding var groups: [UserDictGroup]
    @Binding var draggingId: UUID?
    let onReorder: () -> Void

    func dropEntered(info: DropInfo) {
        guard let fromId = draggingId,
              fromId != targetId,
              let from = groups.firstIndex(where: { $0.id == fromId }),
              let to = groups.firstIndex(where: { $0.id == targetId }),
              from != to else { return }
        withAnimation(.snappy(duration: 0.2)) {
            let item = groups.remove(at: from)
            groups.insert(item, at: to)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingId = nil
        onReorder()
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

/// 分组详情：管理该组词条（按稳定下标定位）
struct UserDictGroupDetailView: View {
    let groupIndex: Int
    var onChanged: () -> Void

    @State private var document = UserDictDocument.empty
    @State private var showAdd = false
    @State private var showRename = false
    @State private var renameName = ""
    @State private var newCode = ""
    @State private var newText = ""
    @State private var statusMessage: String?
    @State private var entryPendingMove: UserDictEntry?
    @State private var showMoveSheet = false
    @Environment(\.dismiss) private var dismiss

    private var group: UserDictGroup? {
        guard document.groups.indices.contains(groupIndex) else { return nil }
        return document.groups[groupIndex]
    }

    var body: some View {
        List {
            if let statusMessage {
                Section {
                    Text(statusMessage).foregroundStyle(.secondary)
                }
            }

            Section {
                Button("重命名分组") {
                    renameName = group?.name ?? ""
                    showRename = true
                }
                Button("删除分组", role: .destructive) {
                    deleteGroup()
                }
            }

            Section("词条（\(group?.entries.count ?? 0)）") {
                if let group, !group.entries.isEmpty {
                    ForEach(group.entries) { entry in
                        HStack {
                            Text(entry.text)
                            Spacer()
                            Text(entry.code)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .contextMenu {
                            if document.groups.count > 1 {
                                Button("移动到其他分组…") {
                                    entryPendingMove = entry
                                    showMoveSheet = true
                                }
                            }
                            Button("删除", role: .destructive) {
                                try? UserDictWriter.removeEntry(entry, fromGroupIndex: groupIndex)
                                reload(allowDismissIfMissing: false)
                                onChanged()
                            }
                        }
                    }
                    .onDelete(perform: deleteEntries)
                } else {
                    Text("暂无词条，点右上角添加").foregroundStyle(.tertiary)
                }
            }
        }
        .navigationTitle(group?.displayName ?? "分组")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("添加", systemImage: "plus") { showAdd = true }
            }
        }
        .onAppear { reload(allowDismissIfMissing: true) }
        .sheet(isPresented: $showAdd) { addSheet }
        .sheet(isPresented: $showMoveSheet) { moveSheet }
        .alert("重命名分组", isPresented: $showRename) {
            TextField("分组名", text: $renameName)
            Button("取消", role: .cancel) {}
            Button("保存") { renameGroup() }
        }
    }

    private var addSheet: some View {
        NavigationStack {
            Form {
                if let group {
                    LabeledContent("目标分组", value: group.displayName)
                }
                TextField("词条", text: $newText)
                    .onChange(of: newText) { value in
                        let word = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        newCode = WubiDictEncoder.encode(word: word)
                    }
                TextField("编码（可改）", text: $newCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                if newCode.isEmpty, !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let hans = WubiDictEncoder.chineseCharacters(in: newText)
                    Text(hans.isEmpty
                         ? "词条中没有汉字，无法自动编码，请手动填写。"
                         : "无法自动编码：请先在「主词库 / 自动编码」生成单字字典，或手动填写编码。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加词条")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAdd = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveEntry() }
                }
            }
        }
    }

    private var moveSheet: some View {
        NavigationStack {
            List {
                ForEach(Array(document.groups.enumerated()), id: \.element.id) { idx, g in
                    let isSource = idx == groupIndex
                    Button {
                        movePending(toIndex: idx)
                    } label: {
                        HStack {
                            Text(g.displayName)
                            if isSource {
                                Text("当前").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(isSource)
                }
            }
            .navigationTitle("移动到分组")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        entryPendingMove = nil
                        showMoveSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func reload(allowDismissIfMissing: Bool) {
        document = UserDictWriter.loadActiveDocument()
        if !document.groups.indices.contains(groupIndex) {
            if allowDismissIfMissing {
                dismiss()
                onChanged()
            }
        }
    }

    private func renameGroup() {
        guard document.groups.indices.contains(groupIndex) else { return }
        var doc = document
        doc.groups[groupIndex].name = renameName.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = doc.groups[groupIndex].displayName
        do {
            try UserDictWriter.saveActiveDocument(doc)
            reload(allowDismissIfMissing: false)
            onChanged()
            statusMessage = "已重命名为「\(display)」"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func deleteGroup() {
        guard document.groups.indices.contains(groupIndex) else { return }
        var doc = document
        doc.groups.remove(at: groupIndex)
        if doc.groups.isEmpty {
            doc.groups = [UserDictGroup(name: "")]
        }
        do {
            try UserDictWriter.saveActiveDocument(doc)
            onChanged()
            dismiss()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func deleteEntries(at offsets: IndexSet) {
        guard let group else { return }
        for index in offsets {
            try? UserDictWriter.removeEntry(group.entries[index], fromGroupIndex: groupIndex)
        }
        reload(allowDismissIfMissing: false)
        onChanged()
    }

    private func saveEntry() {
        let code = newCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, !text.isEmpty else { return }
        do {
            try UserDictWriter.addEntry(UserDictEntry(code: code, text: text), toGroupIndex: groupIndex)
            newCode = ""; newText = ""
            showAdd = false
            reload(allowDismissIfMissing: false)
            onChanged()
            statusMessage = "已保存。回到键盘后会自动部署"
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    private func movePending(toIndex targetIndex: Int) {
        guard let entry = entryPendingMove else { return }
        let name = document.groups.indices.contains(targetIndex)
            ? document.groups[targetIndex].displayName : "目标分组"
        do {
            try UserDictWriter.moveEntries([entry], toGroupIndex: targetIndex)
            entryPendingMove = nil
            showMoveSheet = false
            reload(allowDismissIfMissing: false)
            onChanged()
            statusMessage = "已移动到「\(name)」"
        } catch {
            statusMessage = "移动失败：\(error.localizedDescription)"
        }
    }
}
