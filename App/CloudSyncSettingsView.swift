import SwiftUI

/// API 地址与账号登录（对齐码表助手「同步」配置页）
struct CloudSyncSettingsView: View {
    @State private var baseURL = WubiCloudConfig.baseURL
    @State private var email = WubiCloudConfig.userInfo?.email ?? ""
    @State private var password = ""
    @State private var isLoggingIn = false
    @State private var tip: String?
    @State private var tipIsError = false

    private var userInfo: WubiCloudUserInfo? { WubiCloudConfig.userInfo }

    var body: some View {
        Form {
            Section {
                TextField("https://kylebing.cn/portal/", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit { saveBaseURL() }
                Button("保存地址") { saveBaseURL() }
            } header: {
                Text("请求地址")
            } footer: {
                Text("与码表助手相同的 portal API，默认 https://kylebing.cn/portal/")
            }

            if let user = userInfo, user.isLoggedIn {
                Section("当前账号") {
                    LabeledContent("uid", value: "\(user.uid)")
                    LabeledContent("昵称", value: user.nickname.isEmpty ? "—" : user.nickname)
                    LabeledContent("邮箱", value: user.email)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("JWT")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(user.token)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .textSelection(.enabled)
                    }
                    Button("退出登录", role: .destructive) {
                        WubiCloudConfig.logout()
                        password = ""
                        tip = "已退出登录"
                        tipIsError = false
                    }
                }
            } else {
                Section {
                    TextField("邮箱", text: $email)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                    Button {
                        Task { await login() }
                    } label: {
                        if isLoggingIn {
                            HStack {
                                ProgressView()
                                Text("登录中…")
                            }
                        } else {
                            Text("登录")
                        }
                    }
                    .disabled(isLoggingIn)
                } header: {
                    Text("登录")
                } footer: {
                    Text("portal-go JWT 鉴权。若曾用旧版登录，请重新登录一次。账号：https://kylebing.cn/diary")
                }
            }

            if let tip {
                Section {
                    Text(tip)
                        .foregroundStyle(tipIsError ? .red : .secondary)
                }
            }
        }
        .navigationTitle("同步账号")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            baseURL = WubiCloudConfig.baseURL
            email = WubiCloudConfig.userInfo?.email ?? email
        }
    }

    private func saveBaseURL() {
        WubiCloudConfig.baseURL = baseURL
        baseURL = WubiCloudConfig.baseURL
        tip = "已保存请求地址"
        tipIsError = false
    }

    private func login() async {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mail.isEmpty, !password.isEmpty else {
            tip = "请填写邮箱和密码"
            tipIsError = true
            return
        }
        saveBaseURL()
        isLoggingIn = true
        tip = nil
        defer { isLoggingIn = false }
        do {
            let info = try await WubiCloudAPI.login(email: mail, password: password, baseURL: baseURL)
            password = ""
            tip = "登录成功：\(info.nickname.isEmpty ? info.email : info.nickname)"
            tipIsError = false
        } catch {
            tip = error.localizedDescription
            tipIsError = true
        }
    }
}
