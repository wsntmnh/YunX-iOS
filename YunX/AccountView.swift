import SwiftUI

/// 账号页：夸克 / UC 登录（WKWebView）、退出登录、关于。
struct AccountView: View {
    @EnvironmentObject private var accountStore: AccountStore

    @State private var loginPlatform: PanPlatform?
    @State private var checkNonce = 0
    @State private var loginMessage: String?
    @State private var showLoginMessage = false

    var body: some View {
        NavigationStack {
            List {
                Section("网盘账号") {
                    accountRow(platform: .quark)
                    accountRow(platform: .uc)
                }
                Section("提示") {
                    Text("未登录时可游客解析与下载，单个文件限约 50MB。登录账号后不受大小限制，取链与下载都用账号会话。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text("Cookie 保存在本机钥匙串，不同步、不上传。__puus 约 3 小时过期，应用会在需要时自动刷新；过期后请重新登录。")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                Section("关于") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("云析 iOS 版 1.0.0")
                            .font(.headline)
                        Text("协议实现参考开源项目 YunX（CYQawa/YunX），遵循 AGPL-3.0 开源协议。本应用仅供个人学习与技术交流，下载内容请在 24 小时内删除，版权归原作者所有。")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("账号")
            .sheet(item: $loginPlatform) { platform in
                LoginSheetView(platform: platform, checkNonce: $checkNonce) { cookie in
                    accountStore.saveCookie(platform: platform, cookie: cookie)
                    loginPlatform = nil
                    loginMessage = "\(platform.displayName)登录成功"
                    showLoginMessage = true
                }
            }
            .alert("提示", isPresented: $showLoginMessage) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(loginMessage ?? "")
            }
            .task {
                // 进来时顺手刷新快过期的会话
                for platform in PanPlatform.allCases {
                    await accountStore.refreshIfNeeded(platform: platform)
                }
            }
        }
    }

    private func accountRow(platform: PanPlatform) -> some View {
        HStack(spacing: 12) {
            Image(systemName: platform == .quark ? "cloud.fill" : "cloud")
                .foregroundColor(.blue)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(platform.displayName)
                if accountStore.isLoggedIn(platform) {
                    Text("已登录" + (accountStore.nickname(for: platform).map { " · \($0)" } ?? ""))
                        .font(.caption)
                        .foregroundColor(.green)
                } else {
                    Text("未登录")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            if accountStore.isLoggedIn(platform) {
                Button("退出") {
                    accountStore.logout(platform: platform)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("登录") {
                    loginPlatform = platform
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 登录弹窗

struct LoginSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let platform: PanPlatform
    @Binding var checkNonce: Int
    let onLogin: (String) -> Void

    var body: some View {
        NavigationStack {
            LoginWebView(platform: platform, checkNonce: checkNonce, onLogin: onLogin)
                .navigationTitle("\(platform.displayName)登录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成登录") {
                            checkNonce += 1
                        }
                    }
                }
        }
    }
}
