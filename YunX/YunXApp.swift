import SwiftUI

@main
struct YunXApp: App {
    @StateObject private var accountStore = AccountStore.shared
    @StateObject private var downloadManager = DownloadManager.shared

    var body: some Scene {
        WindowGroup {
            TabView {
                ResolveView()
                    .tabItem {
                        Label("解析", systemImage: "link")
                    }
                DownloadsView()
                    .tabItem {
                        Label("下载", systemImage: "arrow.down.circle")
                    }
                AccountView()
                    .tabItem {
                        Label("账号", systemImage: "person.crop.circle")
                    }
            }
            .environmentObject(accountStore)
            .environmentObject(downloadManager)
        }
    }
}
