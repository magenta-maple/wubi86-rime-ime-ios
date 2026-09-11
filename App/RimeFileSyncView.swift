import SwiftUI

/// 配置文件管理：进入本页自动开局域网服务，离开即关闭
struct RimeFileSyncView: View {
    @ObservedObject private var server = RimeFileSyncServer.shared
    @State private var copied = false

    var body: some View {
        List {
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
                Text("手机与电脑同一 Wi‑Fi，保持本页打开即可管理配置文件；离开本页服务会关闭。部署请回首页点「部署当前配置」。")
            }

            Section("本机目录") {
                Text(RimeFileStore.rootURL.path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("配置文件管理")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            server.start()
            copied = false
        }
        .onDisappear {
            server.stop()
        }
    }
}

#Preview {
    NavigationStack { RimeFileSyncView() }
}
