import SwiftUI

/// 用户词库云端同步：先对比差异，再选方向
struct CloudDictSyncView: View {
    @StateObject private var controller = CloudDictSyncController()
    @State private var refreshTick = 0

    private var loggedIn: Bool { WubiCloudConfig.isLoggedIn }
    private var userLabel: String {
        guard let u = WubiCloudConfig.userInfo else { return "未登录" }
        if !u.nickname.isEmpty { return u.nickname }
        return u.email.isEmpty ? "uid \(u.uid)" : u.email
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    CloudSyncSettingsView()
                } label: {
                    HStack {
                        Label(loggedIn ? userLabel : "API 与登录", systemImage: loggedIn ? "person.crop.circle.fill" : "person.crop.circle")
                        Spacer()
                        Text(loggedIn ? "已登录" : "未登录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let last = WubiCloudConfig.lastSyncAt {
                    LabeledContent("上次同步") {
                        Text(last, style: .relative)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("账号")
            } footer: {
                Text("同步对象：\(WubiCloudConfig.syncDictFileName)（与码表助手用户词库一致）")
            }

            Section {
                Button {
                    Task { await controller.compareWithRemote() }
                } label: {
                    if controller.isComparing {
                        HStack {
                            ProgressView()
                            Text("对比中…")
                        }
                    } else {
                        Label("对比差异后同步", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(!loggedIn || controller.isComparing || controller.isApplying)

                Button {
                    Task { await controller.mergeThenUpload() }
                } label: {
                    Label("本地 + 云：增量合并", systemImage: "plus.circle")
                }
                .disabled(!loggedIn || controller.isApplying)

                Button {
                    Task { await controller.uploadLocalOverwriteRemote() }
                } label: {
                    Label("本地 → 云：覆盖云端", systemImage: "icloud.and.arrow.up")
                }
                .disabled(!loggedIn || controller.isApplying)

                Button {
                    Task { await controller.downloadRemoteOverwriteLocal() }
                } label: {
                    Label("本地 ← 云：覆盖本地", systemImage: "icloud.and.arrow.down")
                }
                .disabled(!loggedIn || controller.isApplying)
            } header: {
                Text("同步")
            } footer: {
                Text("推荐先「对比差异」，确认仅本地 / 仅云端 / 内容不同后再选方向。")
            }

            if let msg = controller.statusMessage {
                Section {
                    Text(msg)
                        .foregroundStyle(controller.statusIsError ? .red : .secondary)
                }
            }

            Section {
                let local = UserDictWriter.loadActiveDocument()
                LabeledContent("本地词条", value: "\(local.entryCount)")
                LabeledContent("分组", value: "\(local.groups.count)")
            } header: {
                Text("本地概览")
            }
            .id(refreshTick)
        }
        .navigationTitle("词库同步")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if controller.isApplying {
                ZStack {
                    Color.black.opacity(0.15).ignoresSafeArea()
                    ProgressView("处理中…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .sheet(isPresented: $controller.showDiffSheet) {
            SyncDiffSheet(controller: controller)
        }
        .onChange(of: controller.showDiffSheet) { open in
            if !open { refreshTick += 1 }
        }
        .onAppear { refreshTick += 1 }
    }
}

/// 线上 / 线下差异面板
private struct SyncDiffSheet: View {
    @ObservedObject var controller: CloudDictSyncController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let result = controller.diffResult {
                    summaryBar(result)
                    Picker("分类", selection: $controller.selectedTab) {
                        ForEach(CloudDictSyncController.DiffTab.allCases) { tab in
                            Text(tabTitle(tab, result: result)).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.vertical, 8)

                    let rows = Array(controller.previewItems(for: controller.selectedTab).prefix(CloudDictSyncController.previewLimit))
                    let remain = max(0, controller.previewItems(for: controller.selectedTab).count - CloudDictSyncController.previewLimit)

                    if rows.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "checkmark.circle")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text(emptyTitle(result))
                                .font(.headline)
                            Text(emptyDescription(result))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                    } else {
                        List {
                            ForEach(rows) { row in
                                switch row {
                                case .word(let item):
                                    wordRow(item)
                                case .changed(let pair):
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(alignment: .firstTextBaseline) {
                                            Text("本地").font(.caption2).foregroundStyle(.secondary)
                                            Text(pair.local.word).fontWeight(.medium)
                                            Text(pair.local.code).foregroundStyle(.secondary)
                                            Text("w\(pair.local.priority)").font(.caption2).foregroundStyle(.tertiary)
                                        }
                                        HStack(alignment: .firstTextBaseline) {
                                            Text("云端").font(.caption2).foregroundStyle(.secondary)
                                            Text(pair.remote.word).fontWeight(.medium)
                                            Text(pair.remote.code).foregroundStyle(.secondary)
                                            Text("w\(pair.remote.priority)").font(.caption2).foregroundStyle(.tertiary)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                            if remain > 0 {
                                Text("还有 \(remain) 条未展示")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .listStyle(.plain)
                    }

                    actionBar(result)
                } else {
                    ProgressView("加载中…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("线上 / 线下差异")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func summaryBar(_ result: DictSyncDiff.Result) -> some View {
        HStack {
            summaryItem(title: "本地", value: "\(result.localCount) 条")
            Divider().frame(height: 28)
            summaryItem(
                title: "云端",
                value: result.hasRemote ? "\(result.remoteCount) 条" : "无备份"
            )
            Divider().frame(height: 28)
            summaryItem(title: "相同", value: "\(result.sameCount) 条")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground))
    }

    private func summaryItem(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
    }

    private func wordRow(_ item: DictSyncDiff.WordItem) -> some View {
        HStack {
            Text(item.word).fontWeight(.medium)
            Text(item.code).foregroundStyle(.secondary)
            if !item.groupName.isEmpty {
                Text(item.groupName)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
            }
            Spacer()
            Text("w\(item.priority)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func actionBar(_ result: DictSyncDiff.Result) -> some View {
        VStack(spacing: 8) {
            if result.isIdentical {
                Text("本地与云端完全一致")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if !result.hasRemote {
                Text("云端尚无该文件备份，可将本地上传")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("本地 → 云") {
                    Task { await controller.uploadLocalOverwriteRemote() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(controller.isApplying)

                Button("本地 ← 云") {
                    Task { await controller.downloadRemoteOverwriteLocal() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!result.hasRemote || controller.isApplying)

                Button("本地 + 云") {
                    Task { await controller.mergeThenUpload() }
                }
                .buttonStyle(.bordered)
                .tint(.green)
                .disabled(controller.isApplying)
            }
        }
        .padding()
        .background(.bar)
    }

    private func tabTitle(_ tab: CloudDictSyncController.DiffTab, result: DictSyncDiff.Result) -> String {
        switch tab {
        case .onlyLocal: return "仅本地 \(result.onlyLocal.count)"
        case .onlyRemote: return "仅云端 \(result.onlyRemote.count)"
        case .changed: return "不同 \(result.changed.count)"
        }
    }

    private func emptyTitle(_ result: DictSyncDiff.Result) -> String {
        if result.isIdentical { return "完全一致" }
        if !result.hasRemote { return "云端无备份" }
        return "此分类无差异"
    }

    private func emptyDescription(_ result: DictSyncDiff.Result) -> String {
        if result.isIdentical { return "无需同步" }
        if !result.hasRemote { return "可点「本地 → 云」上传" }
        return "切换其它分类查看"
    }
}

#Preview {
    NavigationStack { CloudDictSyncView() }
}
