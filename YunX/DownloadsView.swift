import SwiftUI

/// 下载页：任务列表（进度、速度、暂停/继续、取消、重试），点已完成的文件进预览。
struct DownloadsView: View {
    @EnvironmentObject private var downloadManager: DownloadManager

    @State private var previewTask: DownloadTask?
    @State private var confirmDeleteId: UUID?

    var body: some View {
        NavigationStack {
            Group {
                if downloadManager.tasks.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("还没有下载任务")
                            .font(.headline)
                        Text("在「解析」页打开分享链接，点文件旁的下载按钮即可开始下载。\n文件保存在「文件」App → 我的 iPhone → 云析 → Downloads。")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(downloadManager.tasks) { task in
                            taskRow(task)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("下载")
            .sheet(item: $previewTask) { task in
                PreviewView(task: task)
            }
            .alert("删除任务", isPresented: Binding(
                get: { confirmDeleteId != nil },
                set: { if !$0 { confirmDeleteId = nil } }
            )) {
                Button("删除文件和记录", role: .destructive) {
                    if let id = confirmDeleteId {
                        downloadManager.deleteTask(taskId: id)
                    }
                    confirmDeleteId = nil
                }
                Button("取消", role: .cancel) { confirmDeleteId = nil }
            } message: {
                Text("同时删除已下载的文件吗？")
            }
        }
    }

    private func taskRow(_ task: DownloadTask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: fileIconName(for: task.fileName))
                    .foregroundColor(.blue)
                Text(task.fileName)
                    .lineLimit(2)
                    .font(.body)
                Spacer()
                Text(task.platform.shortName)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(4)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if task.state == .completed {
                    previewTask = task
                }
            }

            ProgressView(value: task.progress)
                .progressViewStyle(.linear)

            HStack(spacing: 8) {
                Text("\(formatBytes(task.downloaded)) / \(formatBytes(task.size))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if task.state == .downloading,
                   let speed = downloadManager.speeds[task.id], speed > 0 {
                    Text(formatSpeed(speed))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                if task.state == .failed, let msg = task.errorMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundColor(.red)
                        .lineLimit(1)
                }
                if task.state == .completed {
                    Text("已完成")
                        .font(.caption)
                        .foregroundColor(.green)
                }
                Spacer()
                controlButtons(task)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                confirmDeleteId = task.id
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func controlButtons(_ task: DownloadTask) -> some View {
        switch task.state {
        case .downloading:
            Button {
                downloadManager.pause(taskId: task.id)
            } label: {
                Image(systemName: "pause.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            Button {
                downloadManager.cancel(taskId: task.id)
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.title3)
            }
            .buttonStyle(.plain)
        case .paused:
            Button {
                downloadManager.resume(taskId: task.id)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            Button {
                downloadManager.cancel(taskId: task.id)
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.title3)
            }
            .buttonStyle(.plain)
        case .failed:
            Button {
                downloadManager.retry(taskId: task.id)
            } label: {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)
        case .completed:
            Button {
                previewTask = task
            } label: {
                Image(systemName: "eye")
                    .font(.title3)
            }
            .buttonStyle(.plain)
        }
    }
}
