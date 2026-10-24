import SwiftUI

/// 云端词库：用户词双向同步 + 扩展词库仅拉取
struct CloudDictSyncView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var controller = CloudDictSyncController()
    @State private var refreshTick = 0
    @State private var isPullingExtra = false
    @State private var extraMessage: String?
    @State private var extraIsError = false
    @State private var autoSyncOn = false
    @State private var autoSyncText: String?
    @State private var extraDocument = UserDictDocument.empty
    @State private var userDocument = UserDictDocument.empty
    @State private var avatarURL = ""

    // 相邻分组/分类轮换颜色，名称用字色区分。
    private static let categoryColors: [Color] = [
        .blue, .teal, .indigo, .purple, .pink, .orange, .mint, .cyan, .green, .brown
    ]

    private var loggedIn: Bool { WubiCloudConfig.isLoggedIn }
    private var userLabel: String {
        guard let u = WubiCloudConfig.userInfo else { return "未登录" }
        if !u.nickname.isEmpty { return u.nickname }
        return u.email.isEmpty ? "已登录" : u.email
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    CloudSyncSettingsView()
                } label: {
                    HStack(spacing: 12) {
                        CloudAccountAvatar(urlString: loggedIn ? avatarURL : "", size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loggedIn ? userLabel : "API 与登录")
                            Text(loggedIn ? "已登录" : "未登录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } header: {
                Text("账号")
            }

            // 用户词库：彩色词条/分组概览 + 双向同步操作
            Section {
                userDictOverview
                Toggle("自动同步", isOn: $autoSyncOn)
                    .onChange(of: autoSyncOn) { value in
                        guard UserDictAutoSync.isEnabled != value else { return }
                        UserDictAutoSync.isEnabled = value
                        reloadAutoSyncStatus()
                    }
                // 关闭后不展示上一轮结果，避免把失败提示留在开关下面。
                if autoSyncOn, let autoSyncText {
                    Text(autoSyncText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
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
                    Task { await controller.requestSync(.merge) }
                } label: {
                    Label("本地 + 云：增量合并", systemImage: "plus.circle")
                }
                .disabled(!loggedIn || controller.isComparing || controller.isApplying)

                Button {
                    Task { await controller.requestSync(.upload) }
                } label: {
                    Label("本地 → 云：覆盖云端", systemImage: "icloud.and.arrow.up")
                }
                .disabled(!loggedIn || controller.isComparing || controller.isApplying)

                Button {
                    Task { await controller.requestSync(.download) }
                } label: {
                    Label("本地 ← 云：覆盖本地", systemImage: "icloud.and.arrow.down")
                }
                .disabled(!loggedIn || controller.isComparing || controller.isApplying)

                if let msg = controller.statusMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(controller.statusIsError ? .red : .secondary)
                }
            } header: {
                Text("用户词库")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.teal)
                    .textCase(nil)
            } footer: {
                Text("自动同步与 Mac 相同：打开键盘或本 App 后约 2 秒、改词约 3 秒、前台每 10 分钟。键盘收起后系统不能保证仍每 10 分钟跑，下次打开键盘会补上。需登录并允许键盘完全访问。对象：\(WubiCloudConfig.syncDictFileName)。分组名称颜色不同，字号随词条多少变化。")
            }
            .id("user-\(refreshTick)")

            // 扩展词库：线上镜像，只拉不推。分类用字色和字号区分体量。
            Section {
                extraDictOverview
                Button {
                    Task { await pullExtraDict() }
                } label: {
                    if isPullingExtra {
                        HStack {
                            ProgressView()
                            Text("正在拉取…")
                        }
                    } else {
                        Label("从线上更新扩展词库", systemImage: "arrow.down.circle")
                    }
                }
                .disabled(isPullingExtra || controller.isApplying)
                if let extraMessage {
                    Text(extraMessage)
                        .font(.footnote)
                        .foregroundStyle(extraIsError ? .red : .green)
                }
            } header: {
                Text("扩展词库")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .textCase(nil)
            } footer: {
                Text("\(WubiCloudConfig.extraDictFileName) 是线上数据库的镜像，直接覆盖本地后部署，不做双向同步；无需登录即可拉取。分类名称的颜色不同，字号随词条多少变化。")
            }
            .id("extra-\(refreshTick)")
        }
        .navigationTitle("账户同步")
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
        .modifier(SyncDiffSheetPresenter(
            isPresented: $controller.showDiffSheet,
            controller: controller,
            useFullScreen: horizontalSizeClass == .regular
        ))
        .onChange(of: controller.showDiffSheet) { open in
            if !open { refreshTick += 1 }
        }
        .onAppear {
            refreshTick += 1
            reloadAutoSyncStatus()
            reloadExtraOverview()
            reloadUserOverview()
            reloadAccountAvatar()
            Task { await refreshAccountAvatar() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .wubiCloudAccountDidChange)) { _ in
            reloadAccountAvatar()
            refreshTick += 1
        }
        .onChange(of: refreshTick) { _ in
            reloadExtraOverview()
            reloadUserOverview()
        }
        .onReceive(NotificationCenter.default.publisher(for: .meifengAutoSyncDidFinish)) { _ in
            reloadAutoSyncStatus()
            reloadUserOverview()
        }
    }

    private func reloadAutoSyncStatus() {
        autoSyncOn = UserDictAutoSync.isEnabled
        autoSyncText = autoSyncOn ? UserDictAutoSync.lastResult?.text : nil
    }

    // 头像地址用本地保存的 Portal 用户 avatar 路径。
    private func reloadAccountAvatar() {
        avatarURL = WubiCloudConfig.isLoggedIn ? (WubiCloudConfig.userInfo?.avatar ?? "") : ""
    }

    private func refreshAccountAvatar() async {
        let url = await WubiCloudAPI.refreshStoredAvatar()
        guard WubiCloudConfig.isLoggedIn, !url.isEmpty else {
            reloadAccountAvatar()
            return
        }
        avatarURL = url
    }

    // 重新读本地扩展词库，刷新分类展示。
    private func reloadExtraOverview() {
        extraDocument = ExtraDictUpdater.loadLocalDocument()
    }

    // 重新读本地用户词库，刷新分组展示。
    private func reloadUserOverview() {
        userDocument = UserDictWriter.loadActiveDocument()
    }

    private var extraGroups: [UserDictGroup] {
        extraDocument.groups.filter { !$0.entries.isEmpty }
    }

    private var userGroups: [UserDictGroup] {
        userDocument.groups.filter { !$0.entries.isEmpty }
    }

    // 词条总数用大号字，分类数略小，和下面的分类标签拉开层次。
    private var extraDictOverview: some View {
        dictOverview(
            entryCount: extraDocument.entryCount,
            groups: extraGroups,
            groupUnit: "个分类",
            accent: .blue,
            secondaryAccent: .teal,
            emptyText: "本地还没有扩展词库，登录后可从线上拉取。",
            lastAt: WubiCloudConfig.lastExtraPullAt,
            lastLabel: "上次更新"
        )
    }

    // 用户词库同样用彩色数字区展示词条与分组。
    private var userDictOverview: some View {
        dictOverview(
            entryCount: userDocument.entryCount,
            groups: userGroups,
            groupUnit: "个分组",
            accent: .teal,
            secondaryAccent: .blue,
            emptyText: "本地还没有用户词，可在词库页添加或从云端拉取。",
            lastAt: WubiCloudConfig.lastSyncAt,
            lastLabel: "上次同步"
        )
    }

    private func dictOverview(
        entryCount: Int,
        groups: [UserDictGroup],
        groupUnit: String,
        accent: Color,
        secondaryAccent: Color,
        emptyText: String,
        lastAt: Date?,
        lastLabel: String
    ) -> some View {
        let maxCount = groups.map(\.entries.count).max() ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                coloredStat(value: entryCount, unit: "条", color: accent, size: 32)
                coloredStat(value: groups.count, unit: groupUnit, color: secondaryAccent, size: 22)
                Spacer(minLength: 0)
            }
            if let lastAt {
                HStack(spacing: 4) {
                    Text(lastLabel)
                    Text(lastAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if groups.isEmpty {
                Text(emptyText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ExtraCategoryFlow(spacing: 8, lineSpacing: 8) {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        categoryChip(group, index: index, maxCount: maxCount)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func coloredStat(value: Int, unit: String, color: Color, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text("\(value)")
                .font(.system(size: size, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
            Text(unit)
                .font(.system(size: max(12, size * 0.42), weight: .medium))
                .foregroundStyle(color.opacity(0.8))
        }
    }

    // 分组/分类名用色，词条越多字号越大。
    private func categoryChip(_ group: UserDictGroup, index: Int, maxCount: Int) -> some View {
        let color = Self.categoryColors[index % Self.categoryColors.count]
        let nameSize = categoryFontSize(count: group.entries.count, maxCount: maxCount)
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(group.displayName)
                .font(.system(size: nameSize, weight: nameSize >= 17 ? .semibold : .medium))
                .foregroundStyle(color)
                .lineLimit(1)
            Text("\(group.entries.count)")
                .font(.system(size: max(11, nameSize - 3), weight: .regular, design: .rounded))
                .foregroundStyle(color.opacity(0.72))
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }

    // 按相对词条数分四档字号，大类更醒目。
    private func categoryFontSize(count: Int, maxCount: Int) -> CGFloat {
        guard maxCount > 0, count > 0 else { return 13 }
        let ratio = Double(count) / Double(maxCount)
        switch ratio {
        case 0.45...: return 19
        case 0.18..<0.45: return 17
        case 0.06..<0.18: return 15
        default: return 13
        }
    }

    private func pullExtraDict() async {
        isPullingExtra = true
        extraMessage = nil
        defer { isPullingExtra = false }
        do {
            let items = try await WubiCloudAPI.pullExtraDict()
            let result = try ExtraDictUpdater.applyOnlineItems(items)
            extraIsError = false
            extraMessage = "新增 \(result.added) 条，扩展词库共 \(result.wordCount) 条"
            refreshTick += 1
        } catch {
            extraIsError = true
            extraMessage = error.localizedDescription
        }
    }
}

/// iPhone 用 sheet；iPad 用全屏，避免系统小卡片几乎无法操作
private struct SyncDiffSheetPresenter: ViewModifier {
    @Binding var isPresented: Bool
    @ObservedObject var controller: CloudDictSyncController
    var useFullScreen: Bool

    func body(content: Content) -> some View {
        if useFullScreen {
            content.fullScreenCover(isPresented: $isPresented) {
                SyncDiffSheet(controller: controller)
            }
        } else {
            content.sheet(isPresented: $isPresented) {
                SyncDiffSheet(controller: controller)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

/// 线上 / 线下差异面板：展示区别并让用户选手动同步方式
private struct SyncDiffSheet: View {
    @ObservedObject var controller: CloudDictSyncController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var usePadLandscapeLayout: Bool {
        horizontalSizeClass == .regular && verticalSizeClass == .compact
    }

    private var usePadPortraitWideLayout: Bool {
        horizontalSizeClass == .regular && verticalSizeClass == .regular
    }

    var body: some View {
        NavigationStack {
            Group {
                if let result = controller.diffResult {
                    if usePadLandscapeLayout {
                        padLandscapeBody(result)
                    } else {
                        stackedBody(result)
                    }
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

    @ViewBuilder
    private func stackedBody(_ result: DictSyncDiff.Result) -> some View {
        VStack(spacing: 0) {
            headerStack(result)
            diffListSection(result)
                .frame(maxHeight: usePadPortraitWideLayout ? .infinity : nil)
            actionBar(result)
        }
    }

    @ViewBuilder
    private func padLandscapeBody(_ result: DictSyncDiff.Result) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                headerStack(result)
                diffListSection(result)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            ScrollView {
                actionBar(result)
            }
            .frame(width: 340)
            .background(Color(.secondarySystemBackground))
        }
    }

    @ViewBuilder
    private func headerStack(_ result: DictSyncDiff.Result) -> some View {
        if controller.requiresManualChoice || result.isLargeDivergence {
            largeDiffBanner(result)
        }
        summaryBar(result)
        divergenceTabBar(result)
    }

    @ViewBuilder
    private func diffListSection(_ result: DictSyncDiff.Result) -> some View {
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
                                Text(metaLabel(pair.local)).font(.caption2).foregroundStyle(.tertiary)
                            }
                            HStack(alignment: .firstTextBaseline) {
                                Text("云端").font(.caption2).foregroundStyle(.secondary)
                                Text(pair.remote.word).fontWeight(.medium)
                                Text(pair.remote.code).foregroundStyle(.secondary)
                                Text(metaLabel(pair.remote)).font(.caption2).foregroundStyle(.tertiary)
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
    }

    private func largeDiffBanner(_ result: DictSyncDiff.Result) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("差异较大，请确认同步方式")
                    .font(.subheadline.weight(.semibold))
                Text(result.largeDivergenceHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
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

    // 三类差异数量可点选，替代分段控件，避免与信息行重复
    private func divergenceTabBar(_ result: DictSyncDiff.Result) -> some View {
        HStack(spacing: 8) {
            selectableDivergenceChip(
                tab: .onlyLocal,
                title: "仅本地",
                count: result.onlyLocal.count,
                color: .blue
            )
            selectableDivergenceChip(
                tab: .onlyRemote,
                title: "仅云端",
                count: result.onlyRemote.count,
                color: .teal
            )
            selectableDivergenceChip(
                tab: .changed,
                title: "内容不同",
                count: result.changed.count,
                color: .orange
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func selectableDivergenceChip(
        tab: CloudDictSyncController.DiffTab,
        title: String,
        count: Int,
        color: Color
    ) -> some View {
        let selected = controller.selectedTab == tab
        return Button {
            controller.selectedTab = tab
        } label: {
            VStack(spacing: 2) {
                Text("\(count)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(selected ? color : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(color.opacity(selected ? 0.18 : 0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? color : Color.clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summaryItem(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
    }

    // 空权重显示成破折号，和写成 0 的行区分开。
    private func weightLabel(_ priority: String) -> String {
        priority.isEmpty ? "—" : "w\(priority)"
    }

    private func metaLabel(_ item: DictSyncDiff.WordItem) -> String {
        var parts: [String] = []
        if !item.priority.isEmpty { parts.append(weightLabel(item.priority)) }
        if !item.note.isEmpty { parts.append("备注 \(item.note)") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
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
            Text(metaLabel(item))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        }
    }

    private func actionBar(_ result: DictSyncDiff.Result) -> some View {
        VStack(alignment: .center, spacing: 10) {
            if result.isIdentical {
                Text("本地与云端完全一致")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else if !result.hasRemote {
                Text("云端尚无该文件备份，可将本地上传")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else if result.isLargeDivergence {
                Text("请根据上方差异选择一种同步方式")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }

            // 三种方式竖排，带简短说明，避免误点
            VStack(alignment: .center, spacing: 8) {
                syncActionButton(
                    title: "本地 → 云：覆盖云端",
                    subtitle: "用本地整份替换云端（本地为空会清空云端）",
                    tint: .blue,
                    prominent: true,
                    disabled: controller.isApplying
                ) {
                    Task { await controller.confirmSync(.upload) }
                }
                syncActionButton(
                    title: "本地 ← 云：覆盖本地",
                    subtitle: "用云端整份替换本地并部署",
                    tint: .indigo,
                    prominent: true,
                    disabled: !result.hasRemote || controller.isApplying
                ) {
                    Task { await controller.confirmSync(.download) }
                }
                syncActionButton(
                    title: "本地 + 云：增量合并",
                    subtitle: "保留两边独有词条后上传",
                    tint: .green,
                    prominent: false,
                    disabled: controller.isApplying
                ) {
                    Task { await controller.confirmSync(.merge) }
                }
            }
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder
    private func syncActionButton(
        title: String,
        subtitle: String,
        tint: Color,
        prominent: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let label = VStack(alignment: .center, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(prominent ? Color.white.opacity(0.85) : Color.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)

        if prominent {
            Button(action: action) { label }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .disabled(disabled)
        } else {
            Button(action: action) { label }
                .buttonStyle(.bordered)
                .tint(tint)
                .disabled(disabled)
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

// 分类标签按可用宽度自动换行。
private struct ExtraCategoryFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = resolvedWidth(proposal)
        let height = rows(width: width, subviews: subviews).last.map { $0.maxY } ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in rows(width: bounds.width, subviews: subviews) {
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + item.y),
                    proposal: ProposedViewSize(width: item.size.width, height: item.size.height)
                )
            }
        }
    }

    private func resolvedWidth(_ proposal: ProposedViewSize) -> CGFloat {
        if let width = proposal.width, width.isFinite, width > 1 { return width }
        return 360
    }

    private struct Item {
        var index: Int
        var x: CGFloat
        var y: CGFloat
        var size: CGSize
    }

    private struct Row {
        var items: [Item]
        var maxY: CGFloat
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var result: [Row] = []
        var items: [Item] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        let limit = width.isFinite && width > 1 ? width : 360
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if x > 0, x + size.width > limit {
                result.append(Row(items: items, maxY: y + rowHeight))
                items = []
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            items.append(Item(index: index, x: x, y: y, size: size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        if !items.isEmpty {
            result.append(Row(items: items, maxY: y + rowHeight))
        }
        return result
    }
}

#Preview {
    NavigationStack { CloudDictSyncView() }
}
