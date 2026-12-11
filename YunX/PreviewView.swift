import SwiftUI
import AVKit

/// 下载完成后的文件预览：图片 / 视频 / 音频 / 文本原生查看，其他类型提示用文件 App 打开。
struct PreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var downloadManager: DownloadManager

    let task: DownloadTask

    var body: some View {
        NavigationStack {
            Group {
                if isPreviewableImage(task.fileName) {
                    imagePreview
                } else if isPreviewableVideo(task.fileName) {
                    VideoPreviewView(url: downloadManager.localURL(for: task), fileName: task.fileName)
                } else if isPreviewableAudio(task.fileName) {
                    AudioPreviewView(url: downloadManager.localURL(for: task), fileName: task.fileName)
                } else if isPreviewableText(task.fileName) {
                    textPreview
                } else {
                    unsupportedPreview
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var imagePreview: some View {
        let url = downloadManager.localURL(for: task)
        return Group {
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .navigationTitle(task.fileName)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                unsupportedPreview
            }
        }
    }

    private var textPreview: some View {
        let url = downloadManager.localURL(for: task)
        let content = (try? String(contentsOf: url, encoding: .utf8)) ?? "无法以文本方式打开这个文件。"
        return ScrollView {
            Text(content)
                .font(.system(.body, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(task.fileName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var unsupportedPreview: some View {
        VStack(spacing: 14) {
            Image(systemName: fileIconName(for: task.fileName))
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text(task.fileName)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("已保存 \(formatBytes(task.size))，此类型不支持在应用内预览。\n请用系统「文件」App 打开：我的 iPhone → 云析 → Downloads。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(task.fileName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 视频预览

struct VideoPreviewView: View {
    let url: URL
    let fileName: String

    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player = player {
                VideoPlayer(player: player)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(fileName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if player == nil {
                player = AVPlayer(url: url)
            }
        }
        .onDisappear {
            player?.pause()
        }
    }
}

// MARK: - 音频预览

struct AudioPreviewView: View {
    let url: URL
    let fileName: String

    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "music.note")
                .font(.system(size: 64))
                .foregroundColor(.blue)
            Text(fileName)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            HStack {
                Text(timeString(currentTime))
                Slider(value: Binding(
                    get: { currentTime },
                    set: { seek(to: $0) }
                ), in: 0...max(duration, 1))
                Text(timeString(duration))
            }
            .font(.caption)
            .foregroundColor(.secondary)
            .padding(.horizontal)
            Button {
                togglePlay()
            } label: {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 64))
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.top, 60)
        .navigationTitle(fileName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: setupPlayer)
        .onDisappear(perform: stopPlayer)
    }

    private func setupPlayer() {
        let player = AVPlayer(url: url)
        self.player = player
        Task {
            if let itemDuration = try? await player.currentItem?.asset.load(.duration),
               itemDuration.isNumeric {
                await MainActor.run {
                    duration = CMTimeGetSeconds(itemDuration)
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            guard let player = self.player else { return }
            self.currentTime = CMTimeGetSeconds(player.currentTime())
            if let item = player.currentItem, item.duration.isNumeric {
                self.duration = CMTimeGetSeconds(item.duration)
            }
        }
    }

    private func stopPlayer() {
        timer?.invalidate()
        timer = nil
        player?.pause()
        player = nil
    }

    private func togglePlay() {
        guard let player = player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    private func seek(to seconds: Double) {
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        currentTime = seconds
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
