import Foundation

// MARK: - 平台

enum PanPlatform: String, CaseIterable, Codable, Identifiable {
    case quark
    case uc

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .quark: return "夸克网盘"
        case .uc: return "UC网盘"
        }
    }

    var shortName: String {
        switch self {
        case .quark: return "夸克"
        case .uc: return "UC"
        }
    }
}

// MARK: - 分享解析结果

struct ParsedShare: Equatable {
    let platform: PanPlatform
    let shareId: String
    let pwd: String?
}

// MARK: - 分享凭证

struct ShareToken {
    let stoken: String
    let title: String
    let firstFid: String
}

// MARK: - 文件/目录项

struct ShareFile: Identifiable, Equatable {
    let id: String
    let fid: String
    let name: String
    let size: Int64
    let isDir: Bool
    let pdirFid: String
    let fidToken: String
    let modifyTime: String

    init(fid: String, name: String, size: Int64, isDir: Bool, pdirFid: String, fidToken: String, modifyTime: String = "") {
        self.id = fid
        self.fid = fid
        self.name = name
        self.size = size
        self.isDir = isDir
        self.pdirFid = pdirFid
        self.fidToken = fidToken
        self.modifyTime = modifyTime
    }
}

// MARK: - 下载直链

struct DownloadLink {
    let fid: String
    let filename: String
    let downloadUrl: String
    let size: Int64
    /// 游客态令牌（如 `__pugs=xxx`），下载文件本身时必须当 Cookie 带上；登录态为空串
    let guestCookie: String
}

// MARK: - 目录面包屑节点

struct DirNode: Hashable {
    let fid: String
    let name: String
}

// MARK: - 错误

enum PanError: Error {
    case network(String)
    case server(String, code: Int)
    case loginRequired
    case guestSizeLimit
    case emptyResponse

    var message: String {
        switch self {
        case .network(let m): return m
        case .server(let m, _): return m.isEmpty ? "请求失败" : m
        case .loginRequired: return "需要登录账号"
        case .guestSizeLimit: return "文件超过游客下载上限（约50MB），登录账号后可下载"
        case .emptyResponse: return "服务端返回为空"
        }
    }

    var code: Int {
        switch self {
        case .server(_, let c): return c
        case .loginRequired: return 31001
        case .guestSizeLimit: return 23018
        default: return -1
        }
    }
}

// MARK: - 格式化

func formatBytes(_ bytes: Int64) -> String {
    if bytes < 0 { return "未知大小" }
    if bytes < 1024 { return "\(bytes) B" }
    let kb = Double(bytes) / 1024.0
    if kb < 1024 { return String(format: "%.1f KB", kb) }
    let mb = kb / 1024.0
    if mb < 1024 { return String(format: "%.1f MB", mb) }
    let gb = mb / 1024.0
    return String(format: "%.2f GB", gb)
}

func formatSpeed(_ bytesPerSecond: Double) -> String {
    if bytesPerSecond <= 0 { return "" }
    return formatBytes(Int64(bytesPerSecond)) + "/s"
}

func fileIconName(for fileName: String) -> String {
    let ext = (fileName as NSString).pathExtension.lowercased()
    switch ext {
    case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tiff":
        return "photo"
    case "mp4", "mov", "m4v", "mkv", "avi", "webm", "flv":
        return "film"
    case "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus":
        return "music.note"
    case "pdf":
        return "doc.richtext"
    case "zip", "rar", "7z", "tar", "gz":
        return "archivebox"
    case "txt", "md", "json", "log", "csv":
        return "doc.text"
    case "doc", "docx", "xls", "xlsx", "ppt", "pptx":
        return "doc"
    case "dmg", "apk", "ipa", "exe":
        return "app.badge"
    default:
        return "doc"
    }
}

func isPreviewableImage(_ fileName: String) -> Bool {
    ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp"].contains((fileName as NSString).pathExtension.lowercased())
}

func isPreviewableVideo(_ fileName: String) -> Bool {
    ["mp4", "mov", "m4v", "mkv"].contains((fileName as NSString).pathExtension.lowercased())
}

func isPreviewableAudio(_ fileName: String) -> Bool {
    ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus"].contains((fileName as NSString).pathExtension.lowercased())
}

func isPreviewableText(_ fileName: String) -> Bool {
    ["txt", "md", "json", "log", "csv"].contains((fileName as NSString).pathExtension.lowercased())
}
