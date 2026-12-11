# 云析 iOS 版

网盘分享链接解析 + 下载，iPhone 原生 App。

## v1.0.0 最小版

- **解析**：夸克 / UC 两个网盘。粘贴分享链接（自动识别平台和提取码），浏览文件列表，文件夹可下钻。
- **下载**：进度、速度、暂停/继续（Range 断点续传）、取消、重试；存到 Documents/Downloads，系统“文件”App 可见；图片/视频/音频/文本原生预览。
- **账号**：夸克、UC 各自 WKWebView 登录，Cookie 存钥匙串（ThisDeviceOnly），显示昵称；未登录游客单文件限约 50MB，登录后不限。
- **关于**：AGPL-3.0，协议实现参考开源项目 YunX（CYQawa/YunX）。

## 技术

原生 SwiftUI，iOS 17.0+，Swift 5.0，无第三方依赖，只用 URLSession + WKWebView。
不做上传、转存、其他网盘、视频平台解析。

## 构建

GitHub Actions（macos-26）出未签名 IPA，Sideloadly / AltStore 自签安装。
