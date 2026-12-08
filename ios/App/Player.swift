// 「音乐」App 的播放状态和控制。对应 Mac 版的 server/music.js：
// 每 250ms 报一次状态，格式和那边的监听进程输出的一样（网页里由 ios/web/player.js 接住）。
import MediaPlayer
import UIKit

final class Player {
    /// 状态变成 JSON 文字后交出去
    var onState: ((String) -> Void)?

    private let mp = MPMusicPlayerController.systemMusicPlayer
    private var timer: Timer?
    private var auth = MPMediaLibrary.authorizationStatus()

    /// 开始报状态。第一次会弹出系统的「允许访问媒体资料库」询问
    func watch() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        MPMediaLibrary.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                self?.auth = status
                if status == .authorized { self?.mp.beginGeneratingPlaybackNotifications() }
            }
        }
        if auth == .authorized { mp.beginGeneratingPlaybackNotifications() }
    }

    private func tick() {
        var s: [String: Any] = ["ts": Int(Date().timeIntervalSince1970 * 1000), "vol": 100]
        switch auth {
        case .notDetermined:
            s["running"] = false; s["waiting"] = true
        case .denied, .restricted:
            s["running"] = true; s["errno"] = "ios-denied"; s["err"] = "没有访问媒体资料库的权限"
        default:
            s["running"] = true
            let item = mp.nowPlayingItem
            if let item = item {
                s["state"] = mp.playbackState == .playing || mp.playbackState == .seekingForward || mp.playbackState == .seekingBackward ? "playing" : "paused"
                let pid = Self.pid(item)
                let pos = mp.currentPlaybackTime
                s["pid"] = pid
                s["pos"] = pos.isFinite ? max(0, pos) : 0
                s["track"] = [
                    "pid": pid,
                    "name": item.title ?? "",
                    "artist": item.artist ?? "",
                    "album": item.albumTitle ?? "",
                    "duration": item.playbackDuration,
                    "genre": item.genre ?? "",
                ] as [String: Any]
            } else {
                s["state"] = "stopped"
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: s), let json = String(data: data, encoding: .utf8) else { return }
        onState?(json)
    }

    /// 歌曲的编号：资料库里的歌用资料库编号（16 位十六进制，样子和 Mac 上的一样）；
    /// 不在资料库里的（直接从 Apple Music 目录播的）用商店编号；都没有就留空，由网页那边按歌名 + 歌手算一个
    private static func pid(_ item: MPMediaItem) -> String {
        if item.persistentID != 0 { return String(format: "%016llX", item.persistentID) }
        let store = item.playbackStoreID
        return store.isEmpty || store == "0" ? "" : "am-\(store)"
    }

    func command(_ cmd: String, _ a: String) {
        guard auth == .authorized else { return }
        switch cmd {
        case "playpause": if mp.playbackState == .playing { mp.pause() } else { mp.play() }
        case "play": mp.play()
        case "pause": mp.pause()
        case "next": mp.skipToNextItem()
        case "prev": if mp.currentPlaybackTime > 3 { mp.skipToBeginning() } else { mp.skipToPreviousItem() }
        case "seek": if let t = Double(a) { mp.currentPlaybackTime = max(0, t) }
        default: break // volume、playTrack：以后再做
        }
    }

    /// 正在播的这首歌的封面（JPEG）。拿不到时网页会改用歌词源给的封面
    func artwork() -> Data? {
        guard auth == .authorized else { return nil }
        return mp.nowPlayingItem?.artwork?.image(at: CGSize(width: 600, height: 600))?.jpegData(compressionQuality: 0.9)
    }
}
