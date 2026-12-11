import SwiftUI
import UIKit

/// 解析页：粘贴分享链接 → 取分享 Token → 浏览文件列表 → 下载。
struct ResolveView: View {
    @EnvironmentObject private var accountStore: AccountStore
    @EnvironmentObject private var downloadManager: DownloadManager

    @State private var inputText = ""
    @State private var parsed: ParsedShare?
    @State private var shareTitle = ""
    @State private var shareToken = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var hasParsed = false

    private let guestLimit: Int64 = 50 * 1024 * 1024

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                inputSection
                if hasParsed, let parsed = parsed {
                    ShareFileListView(
                        platform: parsed.platform,
                        shareId: parsed.shareId,
                        pwd: parsed.pwd,
                        stoken: shareToken,
                        pdirFid: "0",
                        title: shareTitle.isEmpty ? parsed.shareId : shareTitle,
                        isRoot: true,
                        onDownload: startDownload
                    )
                    .id("\(parsed.platform.rawValue)-\(parsed.shareId)-\(shareToken)")
                } else {
                    emptyHint
                }
            }
            .navigationTitle("解析")
            .alert("提示", isPresented: $showError) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .onAppear(perform: autoDetectClipboard)
        }
    }

    // MARK: - 输入区

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("粘贴夸克 / UC 网盘分享链接", text: $inputText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .lineLimit(3)
                Button("粘贴") {
                    pasteFromClipboard()
                }
                .buttonStyle(.bordered)
            }
            if let parsed = parsed {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("已识别：\(parsed.platform.displayName)")
                        .font(.subheadline)
                    if let pwd = parsed.pwd, !pwd.isEmpty {
                        Text("提取码：\(pwd)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if !shareTitle.isEmpty {
                        Text(shareTitle)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Button(action: parseShare) {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text("解析")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
    }

    private var emptyHint: some View {
        VStack(spacing: 12) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 44))
                .foregroundColor(.secondary)
            Text("粘贴夸克或 UC 网盘的分享链接")
                .font(.headline)
            Text("支持 pan.quark.cn/s/xxx 与 drive.uc.cn/s/xxx，提取码可写在链接里或文案中。\n未登录时单个文件限约 50MB，登录账号后不限大小。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 剪贴板

    private func autoDetectClipboard() {
        guard inputText.isEmpty,
              let text = UIPasteboard.general.string,
              let found = ShareLinkParser.parse(text) else { return }
        inputText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        parsed = found
    }

    private func pasteFromClipboard() {
        guard let text = UIPasteboard.general.string else { return }
        inputText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let found = ShareLinkParser.parse(text) {
            parsed = found
        } else {
            showErrorMessage("剪贴板里没有夸克或 UC 网盘的分享链接")
        }
    }

    // MARK: - 解析

    private func parseShare() {
        guard let found = ShareLinkParser.parse(inputText) else {
            showErrorMessage("识别不到夸克或 UC 网盘的分享链接，请检查链接是否完整")
            return
        }
        parsed = found
        hasParsed = false
        shareTitle = ""
        isLoading = true
        Task {
            do {
                let cookie = accountStore.cookie(for: found.platform) ?? ""
                let token = try await PanAPI.shared.fetchShareToken(
                    platform: found.platform, shareId: found.shareId, pwd: found.pwd, cookie: cookie)
                await MainActor.run {
                    shareTitle = token.title
                    shareToken = token.stoken
                    hasParsed = true
                    isLoading = false
                }
            } catch let error as PanError {
                await MainActor.run {
                    isLoading = false
                    showErrorMessage(error.message)
                }
            } catch {
                await MainActor.run {
                    isLoading = false
                    showErrorMessage(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - 下载

    private func startDownload(file: ShareFile, stoken: String) {
        guard let parsed = parsed else { return }
        let platform = parsed.platform
        if !accountStore.isLoggedIn(platform) && file.size > guestLimit {
            showErrorMessage("文件超过游客下载上限（约50MB），登录账号后可下载")
            return
        }
        Task {
            do {
                let link: DownloadLink
                if let cookie = accountStore.cookie(for: platform), accountStore.isLoggedIn(platform) {
                    do {
                        link = try await PanAPI.shared.fetchLoggedInDownloadLink(
                            platform: platform, fid: file.fid, fidToken: file.fidToken,
                            shareId: parsed.shareId, stoken: stoken, cookie: cookie)
                    } catch let error as PanError where error.code == 31001 {
                        // 登录态失效：刷新一次再试
                        if let refreshed = await accountStore.forceRefresh(platform: platform) {
                            link = try await PanAPI.shared.fetchLoggedInDownloadLink(
                                platform: platform, fid: file.fid, fidToken: file.fidToken,
                                shareId: parsed.shareId, stoken: stoken, cookie: refreshed)
                        } else {
                            throw PanError.loginRequired
                        }
                    }
                } else {
                    link = try await PanAPI.shared.fetchGuestDownloadLink(
                        platform: platform, fid: file.fid, fidToken: file.fidToken,
                        shareId: parsed.shareId, stoken: stoken)
                }
                await MainActor.run {
                    downloadManager.enqueue(
                        platform: platform, file: file, link: link,
                        shareId: parsed.shareId, stoken: stoken)
                    showErrorMessage("已开始下载：\(file.name)，可在「下载」页查看进度")
                }
            } catch let error as PanError {
                await MainActor.run { showErrorMessage(error.message) }
            } catch {
                await MainActor.run { showErrorMessage(error.localizedDescription) }
            }
        }
    }

    private func showErrorMessage(_ message: String) {
        errorMessage = message
        showError = true
    }
}

// MARK: - 文件列表（一级目录）

struct ShareFileListView: View {
    @EnvironmentObject private var accountStore: AccountStore

    let platform: PanPlatform
    let shareId: String
    let pwd: String?
    let stoken: String
    let pdirFid: String
    let title: String
    let isRoot: Bool
    let onDownload: (ShareFile, String) -> Void

    @State private var files: [ShareFile] = []
    @State private var currentStoken: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showError = false

    private let guestLimit: Int64 = 50 * 1024 * 1024

    var body: some View {
        Group {
            if isLoading && files.isEmpty {
                ProgressView("加载中…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary)
                    Text("这个目录是空的")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(files) { file in
                    if file.isDir {
                        NavigationLink(value: DirNode(fid: file.fid, name: file.name)) {
                            fileRow(file)
                        }
                    } else {
                        fileRow(file)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: DirNode.self) { node in
            ShareFileListView(
                platform: platform,
                shareId: shareId,
                pwd: pwd,
                stoken: currentStoken,
                pdirFid: node.fid,
                title: node.name,
                isRoot: false,
                onDownload: onDownload
            )
        }
        .alert("提示", isPresented: $showError) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task { await loadFiles() }
        .refreshable { await loadFiles() }
    }

    private func fileRow(_ file: ShareFile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: file.isDir ? "folder.fill" : fileIconName(for: file.name))
                .foregroundColor(file.isDir ? .orange : .blue)
                .font(.title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .lineLimit(2)
                    .font(.body)
                if !file.isDir {
                    Text(formatBytes(file.size))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            if !file.isDir {
                let needsLogin = !accountStore.isLoggedIn(platform) && file.size > guestLimit
                if needsLogin {
                    Text("需登录")
                        .font(.caption)
                        .foregroundColor(.red)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.12))
                        .cornerRadius(4)
                }
                Button {
                    onDownload(file, currentStoken)
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(needsLogin)
            }
        }
        .contentShape(Rectangle())
    }

    private func loadFiles() async {
        isLoading = true
        defer { isLoading = false }
        do {
            var token = stoken
            if token.isEmpty {
                let cookie = accountStore.cookie(for: platform) ?? ""
                let fetched = try await PanAPI.shared.fetchShareToken(
                    platform: platform, shareId: shareId, pwd: pwd, cookie: cookie)
                token = fetched.stoken
            }
            let cookie = accountStore.cookie(for: platform) ?? ""
            let list = try await PanAPI.shared.fetchShareFiles(
                platform: platform, shareId: shareId, pwd: pwd,
                stoken: token, pdirFid: pdirFid, cookie: cookie)
            await MainActor.run {
                currentStoken = token
                files = list
            }
        } catch let error as PanError {
            await MainActor.run {
                errorMessage = error.message
                showError = true
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }
}
