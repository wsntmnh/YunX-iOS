import Foundation

/// 夸克 / UC 网盘分享解析与取链客户端。
/// 协议实现参考开源项目 YunX（CYQawa/YunX，AGPL-3.0）的 QuarkApi.kt / UCApi.kt。
/// 仅用 URLSession，不依赖任何第三方库；Cookie 由调用方显式传，不走系统 Cookie 池。
final class PanAPI {

    // MARK: - 平台配置

    struct Config {
        let apiUserAgent: String
        let guestUserAgent: String
        let guestSecChUa: String?
        let shareTokenURL: String
        let shareDetailURL: String
        let downloadURL: String
        let origin: String
        let referer: String
        let downloadReferer: String
        let accountInfoURL: String
        let configURL: String
    }

    private static let quarkConfig = Config(
        apiUserAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.12-a038f7b798 Safari/537.36 Channel/pckk_other_ch",
        guestUserAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.12-a038f7b798 Safari/537.36 Channel/pckk_other_ch",
        guestSecChUa: nil,
        shareTokenURL: "https://drive-pc.quark.cn/1/clouddrive/share/sharepage/token?pr=ucpro&fr=pc",
        shareDetailURL: "https://drive-pc.quark.cn/1/clouddrive/share/sharepage/detail?pr=ucpro&fr=pc",
        downloadURL: "https://drive-pc.quark.cn/1/clouddrive/file/download?pr=ucpro&fr=pc&sys=win32&ve=3.23.2",
        origin: "https://pan.quark.cn",
        referer: "https://pan.quark.cn/",
        downloadReferer: "https://pan.quark.cn/",
        accountInfoURL: "https://pan.quark.cn/account/info",
        configURL: "https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc"
    )

    private static let ucConfig = Config(
        apiUserAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
        guestUserAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) uc-cloud-drive/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch",
        guestSecChUa: "\"Not=A?Brand\";v=\"99\", \"Chromium\";v=\"100\", \"Google Chrome\";v=\"100\"",
        shareTokenURL: "https://pc-api.uc.cn/1/clouddrive/share/sharepage/token?pr=UCBrowser&fr=pc",
        shareDetailURL: "https://pc-api.uc.cn/1/clouddrive/share/sharepage/v2/detail?pr=UCBrowser&fr=pc",
        downloadURL: "https://pc-api.uc.cn/1/clouddrive/file/download?entry=ft&fr=pc&pr=UCBrowser",
        origin: "https://drive.uc.cn",
        referer: "https://drive.uc.cn/",
        downloadReferer: "https://drive.uc.cn/",
        accountInfoURL: "https://drive.uc.cn/account/info",
        configURL: "https://pc-api.uc.cn/1/clouddrive/config?pr=UCBrowser&fr=pc"
    )

    static func config(for platform: PanPlatform) -> Config {
        switch platform {
        case .quark: return quarkConfig
        case .uc: return ucConfig
        }
    }

    static func loginURL(for platform: PanPlatform) -> URL {
        switch platform {
        case .quark: return URL(string: "https://pan.quark.cn/?fr=pc&platform=pc")!
        case .uc: return URL(string: "https://drive.uc.cn/")!
        }
    }

    // MARK: - 会话

    static let shared = PanAPI()

    private let session: URLSession

    /// 响应里拿到新的 __puus/__pus 时回调（平台，合并后的 Cookie，本次请求用的 Cookie）
    var cookieSink: ((PanPlatform, String, String) -> Void)?

    /// 游客态令牌 __pugs（取链响应 Set-Cookie 下发，约 3 小时有效），按平台缓存
    private var guestPugs: [PanPlatform: String] = [:]

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: config)
    }

    // MARK: - 账号

    /// 验证登录态：success:true 时返回昵称
    func fetchNickname(platform: PanPlatform, cookie: String) async -> String? {
        let cfg = Self.config(for: platform)
        guard let url = URL(string: cfg.accountInfoURL) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue(cfg.apiUserAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["success"] as? Bool == true,
                  let nickname = (json["data"] as? [String: Any])?["nickname"] as? String,
                  !nickname.isEmpty else { return nil }
            return nickname
        } catch {
            return nil
        }
    }

    /// 刷新会话：去掉 __puus 后请求 /config，服务端重新下发 __puus/__pus，合并后返回
    func refreshSession(platform: PanPlatform, cookie: String) async -> String? {
        let cfg = Self.config(for: platform)
        guard let url = URL(string: cfg.configURL) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(CookieUtil.withoutPuus(cookie), forHTTPHeaderField: "Cookie")
        request.setValue(cfg.apiUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(cfg.downloadReferer, forHTTPHeaderField: "Referer")
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            let merged = CookieUtil.mergeFromSetCookies(cookie, setCookieHeader(http))
            if merged != cookie {
                cookieSink?(platform, merged, cookie)
            }
            return merged
        } catch {
            return nil
        }
    }

    // MARK: - 分享解析

    /// 取分享 Token。游客态 cookie 传空串即可。
    func fetchShareToken(platform: PanPlatform, shareId: String, pwd: String?, cookie: String) async throws -> ShareToken {
        let cfg = Self.config(for: platform)
        var body: [String: Any] = ["pwd_id": shareId, "passcode": pwd ?? ""]
        switch platform {
        case .quark:
            body["support_visit_limit_private_share"] = true
        case .uc:
            body["share_for_transfer"] = true
        }
        let data = try await postJSON(urlString: cfg.shareTokenURL, platform: platform, cookie: cookie, body: body, userAgent: cfg.apiUserAgent)
        guard let stoken = data["stoken"] as? String, !stoken.isEmpty else {
            throw PanError.server("分享已失效或不存在", code: -1)
        }
        return ShareToken(
            stoken: stoken,
            title: data["title"] as? String ?? "",
            firstFid: data["first_fid"] as? String ?? ""
        )
    }

    /// 取分享文件列表。pdirFid 为 "0" 时是根目录。
    func fetchShareFiles(platform: PanPlatform, shareId: String, pwd: String?, stoken: String, pdirFid: String, cookie: String) async throws -> [ShareFile] {
        let cfg = Self.config(for: platform)
        switch platform {
        case .quark:
            var comps = URLComponents(string: cfg.shareDetailURL)
            let encodedStoken = stoken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? stoken
            comps?.query = "pr=ucpro&fr=pc&pwd_id=\(shareId)&stoken=\(encodedStoken)&pdir_fid=\(pdirFid)&ver=2&force=0&_page=1&_size=100&_fetch_banner=0&_fetch_share=0&fetch_relate_conversation=0&_fetch_total=1&_sort=file_type:asc,file_name:asc"
            guard let url = comps?.url else { throw PanError.network("列表地址构造失败") }
            var request = URLRequest(url: url)
            if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
            request.setValue(cfg.apiUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(cfg.origin, forHTTPHeaderField: "Origin")
            request.setValue(cfg.referer, forHTTPHeaderField: "Referer")
            let data = try await getData(request: request, platform: platform)
            return parseFileList(platform: platform, data: data)
        case .uc:
            // UC 列表是 POST + JSON body，列表在 data.detail_info.list
            var body: [String: Any] = [
                "pwd_id": shareId,
                "passcode": pwd ?? "",
                "force": 0,
                "page": 1,
                "size": 50,
                "fetch_banner": 1,
                "fetch_share": 1,
                "fetch_total": 1,
                "sort": "file_type:asc,file_name:asc",
                "banner_platform": "other",
                "web_platform": "windows",
                "fetch_error_background": 1
            ]
            if pdirFid != "0" && !pdirFid.isEmpty { body["pdir_fid"] = pdirFid }
            let data = try await postJSON(
                urlString: cfg.shareDetailURL + "&ve=2.5.20",
                platform: platform, cookie: cookie, body: body,
                userAgent: cfg.apiUserAgent,
                extraHeaders: ["Origin": cfg.origin, "Referer": cfg.referer],
                contentType: "application/json;charset=UTF-8"
            )
            return parseUCFileList(data: data)
        }
    }

    // MARK: - 取下载直链

    /// 游客取链（未登录）。响应 Set-Cookie 下发的 __pugs 会缓存并随直链返回，下载文件时必须带上。
    func fetchGuestDownloadLink(platform: PanPlatform, fid: String, fidToken: String, shareId: String, stoken: String) async throws -> DownloadLink {
        let cfg = Self.config(for: platform)
        var body: [String: Any] = [
            "fids": [fid],
            "pwd_id": shareId,
            "stoken": stoken,
            "fids_token": [fidToken]
        ]
        if platform == .quark {
            body["speedup_session"] = ""
            body["token"] = ""
        }
        let cookie = guestPugs[platform] ?? ""
        let (json, http) = try await postJSONOuter(
            urlString: cfg.downloadURL, platform: platform,
            cookie: cookie, body: body,
            userAgent: cfg.guestUserAgent,
            extraHeaders: cfg.guestSecChUa.map { ["Sec-Ch-Ua": $0] }
        )
        if let pugs = CookieUtil.extractPugs(from: setCookieHeader(http)) {
            guestPugs[platform] = pugs
        }
        return try parseDownloadLink(json: json, guestCookie: guestPugs[platform] ?? "")
    }

    /// 登录态取链（免转存），不受游客 50MB 限制。响应里的 __puus/__pus 会合并回会话。
    func fetchLoggedInDownloadLink(platform: PanPlatform, fid: String, fidToken: String, shareId: String, stoken: String, cookie: String) async throws -> DownloadLink {
        let cfg = Self.config(for: platform)
        var body: [String: Any] = [
            "fids": [fid],
            "pwd_id": shareId,
            "stoken": stoken,
            "fids_token": [fidToken]
        ]
        if platform == .quark {
            body["speedup_session"] = ""
            body["token"] = ""
        }
        let (json, http) = try await postJSONOuter(
            urlString: cfg.downloadURL, platform: platform,
            cookie: cookie, body: body,
            userAgent: cfg.apiUserAgent
        )
        let merged = CookieUtil.mergeFromSetCookies(cookie, setCookieHeader(http))
        if merged != cookie {
            cookieSink?(platform, merged, cookie)
        }
        return try parseDownloadLink(json: json, guestCookie: "")
    }

    // MARK: - 请求底层

    private func postJSON(urlString: String, platform: PanPlatform, cookie: String, body: [String: Any], userAgent: String, extraHeaders: [String: String]? = nil, contentType: String = "application/json") async throws -> [String: Any] {
        let (json, _) = try await postJSONRaw(urlString: urlString, platform: platform, cookie: cookie, body: body, userAgent: userAgent, extraHeaders: extraHeaders, contentType: contentType)
        return json
    }

    /// POST JSON，返回解析后的 data 字典；status != 200 时按服务端 message 抛错
    private func postJSONRaw(urlString: String, platform: PanPlatform, cookie: String, body: [String: Any], userAgent: String, extraHeaders: [String: String]? = nil, contentType: String = "application/json") async throws -> ([String: Any], HTTPURLResponse) {
        let (json, http) = try await postJSONOuter(urlString: urlString, platform: platform, cookie: cookie, body: body, userAgent: userAgent, extraHeaders: extraHeaders, contentType: contentType)
        if (json["status"] as? Int) != 200 {
            throw mapServerError(json: json)
        }
        guard let dataDict = json["data"] as? [String: Any] else {
            throw PanError.emptyResponse
        }
        return (dataDict, http)
    }

    /// POST JSON，返回外层完整 JSON（不校验 status，供取链接口按 status/code 自行判断）
    private func postJSONOuter(urlString: String, platform: PanPlatform, cookie: String, body: [String: Any], userAgent: String, extraHeaders: [String: String]? = nil, contentType: String = "application/json") async throws -> ([String: Any], HTTPURLResponse) {
        guard let url = URL(string: urlString) else { throw PanError.network("请求地址无效") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        extraHeaders?.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request: request)
        guard let http = response as? HTTPURLResponse else { throw PanError.network("无响应") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanError.network("服务端返回无法解析（HTTP \(http.statusCode)）")
        }
        return (json, http)
    }

    /// GET，返回解析后的 data 字典；status != 200 时按服务端 message 抛错
    private func getData(request: URLRequest, platform: PanPlatform) async throws -> [String: Any] {
        let (data, response) = try await perform(request: request)
        guard let http = response as? HTTPURLResponse else { throw PanError.network("无响应") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanError.network("服务端返回无法解析（HTTP \(http.statusCode)）")
        }
        if (json["status"] as? Int) != 200 {
            throw mapServerError(json: json)
        }
        guard let dataDict = json["data"] as? [String: Any] else {
            throw PanError.emptyResponse
        }
        return dataDict
    }

    private func perform(request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw PanError.network("网络请求失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 响应解析

    private func parseFileList(platform: PanPlatform, data: [String: Any]) -> [ShareFile] {
        let array = data["list"] as? [[String: Any]] ?? []
        return array.compactMap { parseShareFile($0) }
    }

    private func parseUCFileList(data: [String: Any]) -> [ShareFile] {
        let detail = data["detail_info"] as? [String: Any]
        let array = detail?["list"] as? [[String: Any]] ?? []
        return array.compactMap { parseShareFile($0) }
    }

    private func parseShareFile(_ item: [String: Any]) -> ShareFile? {
        guard let fid = item["fid"] as? String, !fid.isEmpty else { return nil }
        let name = item["file_name"] as? String ?? ""
        let size = (item["size"] as? NSNumber)?.int64Value ?? 0
        let isDir = item["dir"] as? Bool ?? false
        return ShareFile(
            fid: fid,
            name: name,
            size: size,
            isDir: isDir,
            pdirFid: item["pdir_fid"] as? String ?? "",
            fidToken: item["share_fid_token"] as? String ?? "",
            modifyTime: item["updated_at"] as? String ?? ""
        )
    }

    private func parseDownloadLink(json: [String: Any], guestCookie: String) throws -> DownloadLink {
        // 取链接口的失败响应可能没有 status 字段，用 code 识别
        let status = json["status"] as? Int ?? 0
        let code = json["code"] as? Int ?? 0
        if status != 200 && code != 0 {
            throw mapDownloadError(code: code, message: json["message"] as? String ?? "")
        }
        guard let array = json["data"] as? [[String: Any]], let item = array.first else {
            throw PanError.server("未拿到下载直链", code: -1)
        }
        let url = item["download_url"] as? String ?? ""
        guard !url.isEmpty else {
            throw PanError.server("未拿到下载直链", code: -1)
        }
        return DownloadLink(
            fid: item["fid"] as? String ?? "",
            filename: (item["file_name"] as? String)?.isEmpty == false ? (item["file_name"] as? String ?? "") : (item["filename"] as? String ?? ""),
            downloadUrl: url,
            size: (item["size"] as? NSNumber)?.int64Value ?? 0,
            guestCookie: guestCookie
        )
    }

    private func mapServerError(json: [String: Any]) -> PanError {
        let code = json["code"] as? Int ?? 0
        let message = json["message"] as? String ?? ""
        return mapDownloadError(code: code, message: message)
    }

    private func mapDownloadError(code: Int, message: String) -> PanError {
        switch code {
        case 23018:
            return .guestSizeLimit
        case 31001:
            return .loginRequired
        case 14001:
            return .server("分享已失效或不存在", code: code)
        case 41020:
            return .server("分享凭证已过期，请重新解析", code: code)
        default:
            return .server(message.isEmpty ? "请求失败" : message, code: code)
        }
    }

    private func setCookieHeader(_ response: HTTPURLResponse) -> String? {
        // allHeaderFields 的 key 大小写不固定，逐个比对
        for (key, value) in response.allHeaderFields {
            if let k = key as? String, k.lowercased() == "set-cookie",
               let v = value as? String {
                return v
            }
        }
        return nil
    }
}

// MARK: - Cookie 工具

enum CookieUtil {
    private static let tracked = ["__puus", "__pus"]

    /// 把响应 Set-Cookie 里的最新 __puus/__pus 合并回原 Cookie 串
    static func mergeFromSetCookies(_ original: String, _ setCookie: String?) -> String {
        guard let setCookie = setCookie, !setCookie.isEmpty else { return original }
        var cookie = original
        // 多个 Set-Cookie 可能被逗号拼在一起；按 "name=value;" 逐段拆
        for segment in setCookie.components(separatedBy: ";") {
            let kv = segment.trimmingCharacters(in: .whitespaces)
            guard let eq = kv.firstIndex(of: "=") else { continue }
            let name = String(kv[..<eq])
            guard tracked.contains(name) else { continue }
            let value = String(kv[kv.index(after: eq)...])
            cookie = setOrReplace(cookie, name: name, value: value)
        }
        return cookie
    }

    /// 去掉 __puus，用于触发服务端重新下发
    static func withoutPuus(_ cookie: String) -> String {
        cookie.components(separatedBy: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("__puus=") }
            .joined(separator: "; ")
    }

    /// 从 Set-Cookie 头里取出游客态令牌，返回可直接当 Cookie 头用的 `__pugs=值`
    static func extractPugs(from setCookie: String?) -> String? {
        guard let setCookie = setCookie else { return nil }
        guard let range = setCookie.range(of: "__pugs=") else { return nil }
        let rest = setCookie[range.upperBound...]
        let end = rest.firstIndex(where: { $0 == ";" || $0 == "," }) ?? rest.endIndex
        let value = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return "__pugs=\(value)"
    }

    static func isValidCookie(_ cookie: String?) -> Bool {
        guard let cookie = cookie else { return false }
        return cookie.contains("__pus=") && cookie.contains("__puus=")
    }

    private static func setOrReplace(_ cookie: String, name: String, value: String) -> String {
        var parts = cookie.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        let kv = "\(name)=\(value)"
        if let idx = parts.firstIndex(where: { $0.hasPrefix("\(name)=") }) {
            parts[idx] = kv
        } else {
            parts.append(kv)
        }
        return parts.joined(separator: "; ")
    }
}
