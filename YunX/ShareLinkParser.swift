import Foundation

/// 从分享链接或整段分享文案中提取平台、分享短码与提取码。
/// 支持 pan.quark.cn/s/xxx（夸克）、drive.uc.cn/s/xxx（UC）。
/// 提取码来自 ?pwd= 或文案「提取码/访问码/密码：xxxx」。
enum ShareLinkParser {
    private static func makeRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // pattern 都是编译期常量；万一编译失败用空正则兜底，绝不崩溃
        if let re = try? NSRegularExpression(pattern: pattern, options: options) { return re }
        return NSRegularExpression()
    }

    private static let quarkShareIdRegex = makeRegex(#"pan\.quark\.cn/s/([A-Za-z0-9]+)"#, options: .caseInsensitive)
    private static let ucShareIdRegex = makeRegex(#"drive\.uc\.cn/s/([A-Za-z0-9]+)"#, options: .caseInsensitive)
    private static let urlRegex = makeRegex(#"https?://[^\s]+"#)
    private static let pwdInUrlRegex = makeRegex(#"[?&]pwd=([A-Za-z0-9]+)"#)
    private static let pwdInTextRegex = makeRegex(#"(?:提取码|访问码|密码)[：:]\s*([A-Za-z0-9]{4,8})"#)

    private static func firstGroup(_ regex: NSRegularExpression, in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1 else { return nil }
        let groupRange = match.range(at: 1)
        guard groupRange.location != NSNotFound,
              let swiftRange = Range(groupRange, in: text) else { return nil }
        return String(text[swiftRange])
    }

    static func parse(_ text: String) -> ParsedShare? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 先抠出第一个 URL，去掉中文标点和右括号等尾巴
        var url = trimmed
        if let found = firstGroup(urlRegex, in: trimmed) {
            url = found
        }
        url = url.trimmingCharacters(in: CharacterSet(charactersIn: "。，,；;)]}'\""))
        let pwd = firstGroup(pwdInUrlRegex, in: url) ?? firstGroup(pwdInTextRegex, in: trimmed)
        if let sid = firstGroup(quarkShareIdRegex, in: url) {
            return ParsedShare(platform: .quark, shareId: sid, pwd: pwd)
        }
        if let sid = firstGroup(ucShareIdRegex, in: url) {
            return ParsedShare(platform: .uc, shareId: sid, pwd: pwd)
        }
        return nil
    }
}
