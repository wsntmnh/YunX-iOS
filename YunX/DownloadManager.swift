import Foundation

/// 下载任务状态
enum DownloadState: String, Codable {
    case downloading
    case paused
    case completed
    case failed
}

/// 一条下载任务。shareContext 用于重试时重新取直链（直链会过期，不能只存 URL）。
struct DownloadTask: Identifiable, Codable {
    let id: UUID
    let fileName: String
    let platform: PanPlatform
    let size: Int64
    var downloaded: Int64
    var state: DownloadState
    var errorMessage: String?
    var localFileName: String
    // 重试用的分享上下文
    let shareId: String
    let stoken: String
    let fid: String
    let fidToken: String
    // 取链时拿到的直链与游客 Cookie（仅当次有效，重试会重新取）
    var downloadUrl: String?
    var guestCookie: String?

    var progress: Double {
        guard size > 0 else { return 0 }
        return min(1.0, Double(downloaded) / Double(size))
    }
}

/// 下载管理器：单流 Range 断点续传，暂停/继续/取消/重试，任务落盘持久化。
@MainActor
final class DownloadManager: ObservableObject {

    static let shared = DownloadManager()

    @Published private(set) var tasks: [DownloadTask] = []
    /// 实时速度（任务 id → 字节/秒），仅下载中有效
    @Published private(set) var speeds: [UUID: Double] = [:]

    private let accountStore = AccountStore.shared
    private let api = PanAPI.shared
    private var running: [UUID: Task<Void, Never>] = [:]
    private let tasksFileName = "download-tasks.json"

    var downloadsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private init() {
        loadTasks()
        // 上次未完成的任务一律回到暂停态，等用户手动继续
        for i in tasks.indices where tasks[i].state == .downloading {
            tasks[i].state = .paused
        }
    }

    // MARK: - 入队

    /// 用已取到的直链新建任务并开始下载
    func enqueue(platform: PanPlatform, file: ShareFile, link: DownloadLink, shareId: String, stoken: String) {
        let localName = uniqueLocalName(for: link.filename.isEmpty ? file.name : link.filename)
        var task = DownloadTask(
            id: UUID(),
            fileName: link.filename.isEmpty ? file.name : link.filename,
            platform: platform,
            size: file.size > 0 ? file.size : link.size,
            downloaded: 0,
            state: .downloading,
            errorMessage: nil,
            localFileName: localName,
            shareId: shareId,
            stoken: stoken,
            fid: file.fid,
            fidToken: file.fidToken,
            downloadUrl: link.downloadUrl,
            guestCookie: link.guestCookie
        )
        // 已有同名完整文件：直接算完成
        let dest = downloadsDirectory.appendingPathComponent(localName)
        if let existing = try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64,
           task.size > 0, existing >= task.size {
            task.downloaded = task.size
            task.state = .completed
            tasks.insert(task, at: 0)
            saveTasks()
            return
        }
        // 已有部分文件：从断点续传
        if let existing = try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64,
           existing > 0 {
            task.downloaded = existing
        }
        tasks.insert(task, at: 0)
        saveTasks()
        start(taskId: task.id)
    }

    // MARK: - 控制

    func pause(taskId: UUID) {
        running[taskId]?.cancel()
        running[taskId] = nil
        speeds[taskId] = nil
        update(taskId: taskId) { $0.state = .paused; $0.errorMessage = nil }
    }

    func resume(taskId: UUID) {
        guard let task = tasks.first(where: { $0.id == taskId }),
              task.state == .paused || task.state == .failed else { return }
        update(taskId: taskId) { $0.state = .downloading; $0.errorMessage = nil }
        start(taskId: taskId)
    }

    func cancel(taskId: UUID) {
        running[taskId]?.cancel()
        running[taskId] = nil
        speeds[taskId] = nil
        guard let task = tasks.first(where: { $0.id == taskId }) else { return }
        try? FileManager.default.removeItem(at: downloadsDirectory.appendingPathComponent(task.localFileName))
        tasks.removeAll { $0.id == taskId }
        saveTasks()
    }

    func retry(taskId: UUID) {
        guard tasks.contains(where: { $0.id == taskId }) else { return }
        update(taskId: taskId) { $0.state = .downloading; $0.errorMessage = nil; $0.downloadUrl = nil }
        start(taskId: taskId)
    }

    func deleteTask(taskId: UUID) {
        running[taskId]?.cancel()
        running[taskId] = nil
        speeds[taskId] = nil
        guard let task = tasks.first(where: { $0.id == taskId }) else { return }
        try? FileManager.default.removeItem(at: downloadsDirectory.appendingPathComponent(task.localFileName))
        tasks.removeAll { $0.id == taskId }
        saveTasks()
    }

    func localURL(for task: DownloadTask) -> URL {
        downloadsDirectory.appendingPathComponent(task.localFileName)
    }

    // MARK: - 下载执行

    private func start(taskId: UUID) {
        let job = Task { [weak self] in
            guard let self = self else { return }
            await self.runDownload(taskId: taskId)
        }
        running[taskId] = job
    }

    private func runDownload(taskId: UUID) async {
        guard var task = tasks.first(where: { $0.id == taskId }) else { return }
        do {
            // 没有可用直链（重试）时重新取链
            if task.downloadUrl == nil || task.downloadUrl?.isEmpty == true {
                let link = try await fetchLink(for: task)
                task.downloadUrl = link.downloadUrl
                task.guestCookie = link.guestCookie
                update(taskId: taskId) { $0.downloadUrl = link.downloadUrl; $0.guestCookie = link.guestCookie }
            }
            guard let urlString = task.downloadUrl, let url = URL(string: urlString) else {
                throw PanError.server("未拿到下载直链", code: -1)
            }
            try await downloadFile(taskId: taskId, url: url, task: task)
        } catch is CancellationError {
            // 暂停/取消：状态由调用方设置
            return
        } catch let error as PanError {
            update(taskId: taskId) { $0.state = .failed; $0.errorMessage = error.message }
        } catch {
            update(taskId: taskId) { $0.state = .failed; $0.errorMessage = error.localizedDescription }
        }
        speeds[taskId] = nil
        running[taskId] = nil
    }

    /// 取链：登录态优先用账号取链（31001 时刷新一次再试），未登录走游客取链
    private func fetchLink(for task: DownloadTask) async throws -> DownloadLink {
        let platform = task.platform
        if let cookie = accountStore.cookie(for: platform), accountStore.isLoggedIn(platform) {
            do {
                return try await api.fetchLoggedInDownloadLink(
                    platform: platform, fid: task.fid, fidToken: task.fidToken,
                    shareId: task.shareId, stoken: task.stoken, cookie: cookie)
            } catch let error as PanError where error.code == 31001 {
                if let refreshed = await accountStore.forceRefresh(platform: platform) {
                    return try await api.fetchLoggedInDownloadLink(
                        platform: platform, fid: task.fid, fidToken: task.fidToken,
                        shareId: task.shareId, stoken: task.stoken, cookie: refreshed)
                }
                throw PanError.loginRequired
            }
        }
        return try await api.fetchGuestDownloadLink(
            platform: platform, fid: task.fid, fidToken: task.fidToken,
            shareId: task.shareId, stoken: task.stoken)
    }

    private func downloadFile(taskId: UUID, url: URL, task: DownloadTask) async throws {
        let cfg = PanAPI.config(for: task.platform)
        let dest = downloadsDirectory.appendingPathComponent(task.localFileName)
        var downloaded = task.downloaded
        // 校验本地已有部分文件的大小，避免脏数据
        if let existing = try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64 {
            downloaded = existing
        } else {
            downloaded = 0
            FileManager.default.createFile(atPath: dest.path, contents: nil)
        }
        if task.size > 0 && downloaded >= task.size {
            update(taskId: taskId) { $0.downloaded = task.size; $0.state = .completed }
            return
        }

        var request = URLRequest(url: url)
        request.setValue(cfg.downloadReferer, forHTTPHeaderField: "Referer")
        // UC 游客下载用游客 UA（取链与下字节都用它），登录态用账号 UA；夸克两者相同
        let downloadUA = task.guestCookie?.isEmpty == false ? cfg.guestUserAgent : cfg.apiUserAgent
        request.setValue(downloadUA, forHTTPHeaderField: "User-Agent")
        // Cookie：游客态带 __pugs，登录态带账号 Cookie
        if let guest = task.guestCookie, !guest.isEmpty {
            request.setValue(guest, forHTTPHeaderField: "Cookie")
        } else if let cookie = accountStore.cookie(for: task.platform) {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if downloaded > 0 {
            request.setValue("bytes=\(downloaded)-", forHTTPHeaderField: "Range")
        }

        guard let handle = try? FileHandle(forWritingTo: dest) else {
            throw PanError.network("无法写入本地文件")
        }
        defer { try? handle.close() }
        try handle.seekToEnd()

        // URLSession.bytes 按字节迭代太慢，改用 DataTask + delegate 按数据块写文件
        let delegate = FileDownloadDelegate(handle: handle, initialBytes: downloaded)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        let urlTask = session.dataTask(with: request)
        delegate.onProgress = { [weak self] received, speed in
            Task { @MainActor in
                self?.speeds[taskId] = speed
                self?.update(taskId: taskId) { $0.downloaded = received }
            }
        }
        let finalBytes: Int64 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int64, Error>) in
                delegate.completion = { result in
                    switch result {
                    case .success(let bytes): cont.resume(returning: bytes)
                    case .failure(let error): cont.resume(throwing: error)
                    }
                }
                urlTask.resume()
            }
        } onCancel: {
            urlTask.cancel()
        }
        session.finishTasksAndInvalidate()
        update(taskId: taskId) { $0.downloaded = finalBytes }
        if task.size > 0 && finalBytes < task.size {
            throw PanError.network("下载不完整，已下载 \(formatBytes(finalBytes))，共 \(formatBytes(task.size))")
        }
        update(taskId: taskId) { $0.downloaded = finalBytes; $0.state = .completed; $0.errorMessage = nil }
        saveTasks()
    }

    // MARK: - 工具

    private func update(taskId: UUID, _ mutate: (inout DownloadTask) -> Void) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        mutate(&tasks[idx])
        saveTasks()
    }

    private func uniqueLocalName(for fileName: String) -> String {
        let safe = fileName.replacingOccurrences(of: "/", with: "_")
        let dest = downloadsDirectory.appendingPathComponent(safe)
        guard FileManager.default.fileExists(atPath: dest.path) else { return safe }
        // 已有同名文件但未完成（续传会复用它）；只有已完成同名文件才改名
        if let size = try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64,
           let task = tasks.first(where: { $0.localFileName == safe }),
           task.state == .completed, size >= task.size {
            let base = (safe as NSString).deletingPathExtension
            let ext = (safe as NSString).pathExtension
            var i = 2
            while true {
                let candidate = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
                if !FileManager.default.fileExists(atPath: downloadsDirectory.appendingPathComponent(candidate).path) {
                    return candidate
                }
                i += 1
            }
        }
        return safe
    }

    private func tasksFileURL() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent(tasksFileName)
    }

    private func saveTasks() {
        guard let data = try? JSONEncoder().encode(tasks) else { return }
        try? data.write(to: tasksFileURL(), options: .atomic)
    }

    private func loadTasks() {
        guard let data = try? Data(contentsOf: tasksFileURL()),
              let decoded = try? JSONDecoder().decode([DownloadTask].self, from: data) else { return }
        tasks = decoded
    }
}

// MARK: - 文件下载 delegate

/// URLSessionDataDelegate：收到数据块就追加写文件，节流上报进度（约 1 秒一次）。
/// 处理 Range 的几种响应：206 续传；200 表示服务端忽略了 Range，从头覆盖；
/// 416 表示已下完；412/403 是令牌过期。
private final class FileDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let handle: FileHandle
    private(set) var received: Int64
    var onProgress: ((Int64, Double) -> Void)?
    var completion: ((Result<Int64, Error>) -> Void)?

    private var responseError: Error?
    private var windowStart = Date()
    private var windowBytes: Int64 = 0
    private var finished = false

    init(handle: FileHandle, initialBytes: Int64) {
        self.handle = handle
        self.received = initialBytes
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            responseError = PanError.network("下载失败（无响应）")
            completionHandler(.cancel)
            return
        }
        switch http.statusCode {
        case 200...299:
            if http.statusCode == 200 && received > 0 {
                // 服务端忽略了 Range：清空已写部分，从头开始
                try? handle.truncate(atOffset: 0)
                try? handle.seek(toOffset: 0)
                received = 0
            }
            completionHandler(.allow)
        case 416:
            // Range 已满足（本地已下完），直接算完成
            finish(with: .success(received))
            completionHandler(.cancel)
        case 412, 403:
            responseError = PanError.server("下载被拒绝（令牌过期），请重试", code: http.statusCode)
            completionHandler(.cancel)
        default:
            responseError = PanError.network("下载失败（HTTP \(http.statusCode)）")
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle.write(contentsOf: data)
        } catch {
            responseError = PanError.network("写入本地文件失败")
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        windowBytes += Int64(data.count)
        let now = Date()
        let elapsed = now.timeIntervalSince(windowStart)
        if elapsed >= 1.0 {
            onProgress?(received, Double(windowBytes) / elapsed)
            windowStart = now
            windowBytes = 0
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let responseError = responseError {
            finish(with: .failure(responseError))
            return
        }
        if let error = error {
            if (error as? URLError)?.code == .cancelled {
                finish(with: .failure(CancellationError()))
            } else {
                finish(with: .failure(error))
            }
            return
        }
        finish(with: .success(received))
    }

    private func finish(with result: Result<Int64, Error>) {
        guard !finished else { return }
        finished = true
        onProgress?(received, 0)
        completion?(result)
    }
}
