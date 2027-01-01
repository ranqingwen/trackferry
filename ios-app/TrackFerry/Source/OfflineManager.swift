import Foundation

// MARK: - 离线下载中心（批次 4）

/// 一条离线下载记录。
struct OfflineTrack: Codable, Identifiable, Hashable {

    /// 曲库 ref（`track:<id>` / `online:<key>`）。
    let ref: String
    let songId: Int64
    let title: String
    let artist: String
    let album: String?
    let cover: String?
    /// 音频文件在「离线目录」里的文件名。
    let fileName: String
    /// 下载完成时的字节数。
    var sizeBytes: Int64 = 0
    /// `downloading` / `done`。
    var state: String = "downloading"

    var id: String { ref }
}

/// 离线下载管理：URLSession 下载到本地目录，播放时优先用本地文件。
///
/// 目录：Application Support/Offline/，音频和同名 `.json`（歌曲元数据）放一起。
/// 重启后从目录自愈：有文件没记录的会按 `.json` 恢复回来。
/// 注意：故意不加 @MainActor —— AudioPlayerManager.start 是同步方法，
/// 要能在非主线程上下文里直接查本地文件。@Published 的修改都发生在主线程。
final class OfflineManager: NSObject, ObservableObject {

    static let shared = OfflineManager()

    @Published private(set) var tracks: [OfflineTrack] = []
    /// 每条下载的瞬时进度（0…1），按 ref 记。
    @Published private(set) var progress: [String: Double] = [:]
    /// 5.3 缓存超上限时置位，UI 提示。
    @Published var limitNotice = false

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 120
        return URLSession(configuration: config, delegate: delegateBox, delegateQueue: nil)
    }()

    /// URLSession delegate 不能直接 @MainActor，包一层非隔离的盒子。
    private let delegateBox = DelegateBox()

    private let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    override private init() {
        super.init()
        delegateBox.manager = self
        restoreFromDisk()
    }

    // MARK: 查询

    func record(for ref: String) -> OfflineTrack? {
        tracks.first { $0.ref == ref && $0.state == "done" }
    }

    func isOffline(_ ref: String) -> Bool {
        record(for: ref) != nil
    }

    func isBusy(_ ref: String) -> Bool {
        tasks[ref] != nil || tracks.contains { $0.ref == ref && $0.state == "downloading" }
    }

    var doneCount: Int { tracks.filter { $0.state == "done" }.count }

    var totalBytes: Int64 { tracks.filter { $0.state == "done" }.reduce(0) { $0 + $1.sizeBytes } }

    /// 本地音频文件地址。
    func fileURL(for ref: String) -> URL? {
        guard let record = record(for: ref) else { return nil }
        let url = dir.appendingPathComponent(record.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: 下载

    func download(_ song: Song) {
        let ref = APIClient.ref(for: song)
        guard !isOffline(ref), !isBusy(ref) else { return }
        download(ref: ref, song: song)
    }

    func download(online candidate: OnlineCandidate) {
        guard let key = candidate.key else { return }
        let ref = APIClient.ref(online: key)
        guard !isOffline(ref), !isBusy(ref) else { return }
        let song = Song(online: candidate, id: Self.stableID(for: key))
        download(ref: ref, song: song)
    }

    private func download(ref: String, song: Song) {
        // 5.3 缓存上限：超了就不接新下载。
        let limit = ClientPlayPrefs.shared.cacheLimitMB
        if limit > 0, totalBytes > Int64(limit) * 1_048_576 {
            limitNotice = true
            return
        }
        guard let url = try? APIClient.shared.downloadURL(ref: ref) else { return }
        let safe = ref
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "?", with: "_")
        let ext = (song.format ?? "mp3").lowercased()
        let fileName = "\(safe).\(ext)"

        var request = URLRequest(url: url)
        for (k, v) in APIClient.shared.authHeaders { request.setValue(v, forHTTPHeaderField: k) }

        let task = session.downloadTask(with: request)
        tasks[ref] = task

        // 记录先落一份 downloading 状态。
        var record = OfflineTrack(
            ref: ref, songId: song.id, title: song.title, artist: song.artist,
            album: song.album, cover: song.cover, fileName: fileName
        )
        record.state = "downloading"
        upsert(record)
        progress[ref] = 0
        task.resume()
    }


    /// 按 key 算稳定负数 id（和 AudioPlayerManager 同一套）。
    static func stableID(for key: String) -> Int64 {
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return -Int64(hash % 9_000_000_000_000) - 1
    }
    func cancel(_ ref: String) {
        tasks[ref]?.cancel()
        tasks[ref] = nil
        tracks.removeAll { $0.ref == ref && $0.state == "downloading" }
        progress[ref] = nil
    }

    // MARK: 清理

    func delete(_ ref: String) {
        guard let record = tracks.first(where: { $0.ref == ref }) else { return }
        let url = dir.appendingPathComponent(record.fileName)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(record.fileName + ".json"))
        tracks.removeAll { $0.ref == ref }
        progress[ref] = nil
    }

    func deleteAll() {
        for record in tracks { delete(record.ref) }
    }

    // MARK: 落盘

    private func upsert(_ record: OfflineTrack) {
        if let idx = tracks.firstIndex(where: { $0.ref == record.ref && $0.state == record.state }) {
            tracks[idx] = record
        } else {
            tracks.append(record)
        }
        // done 状态把元数据写到磁盘，重启后恢复用。
        if record.state == "done", let data = try? JSONEncoder().encode(record) {
            try? data.write(to: dir.appendingPathComponent(record.fileName + ".json"), options: .atomic)
        }
    }

    private func restoreFromDisk() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let restored: [OfflineTrack] = files.compactMap {
            guard $0.lastPathComponent.hasSuffix(".json") else { return nil }
            return try? JSONDecoder().decode(OfflineTrack.self, from: Data(contentsOf: $0))
        }
        // 只留音频文件还在的。
        tracks = restored.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.fileName).path) }
    }

    // MARK: 下载完成

    fileprivate func moveIn(_ location: URL, for task: URLSessionDownloadTask, response: URLResponse?) {
        let ref = task.originalRequest?.url?.absoluteString
        guard let ref,
              let idx = tracks.firstIndex(where: { $0.state == "downloading" && ref.contains($0.ref) }) else { return }
        let record = tracks[idx]
        let dest = dir.appendingPathComponent(record.fileName)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? 0
            var done = record
            done.state = "done"
            done.sizeBytes = size ?? 0
            tracks.remove(at: idx)
            tracks.append(done)
            if let data = try? JSONEncoder().encode(done) {
                try? data.write(to: dir.appendingPathComponent(done.fileName + ".json"), options: .atomic)
            }
        } catch {
            tracks.remove(at: idx)
        }
        progress[record.ref] = nil
        tasks[record.ref] = nil
    }

    fileprivate func fail(task: URLSessionTask) {
        guard let refStr = task.originalRequest?.url?.absoluteString,
              let idx = tracks.firstIndex(where: { $0.state == "downloading" && refStr.contains($0.ref) }) else { return }
        let ref = tracks[idx].ref
        tracks.remove(at: idx)
        progress[ref] = nil
        tasks[ref] = nil
    }

    fileprivate func updateProgress(bytesWritten: Int64, totalBytes: Int64, task: URLSessionDownloadTask) {
        guard let refStr = task.originalRequest?.url?.absoluteString,
              let record = tracks.first(where: { $0.state == "downloading" && refStr.contains($0.ref) }) else { return }
        if totalBytes > 0 {
            progress[record.ref] = Double(bytesWritten) / Double(totalBytes)
        }
    }
}

// MARK: URLSession delegate 转发

/// 非 MainActor 的 delegate 盒子，把 URLSession 回调转回主线程。
final class DelegateBox: NSObject, URLSessionDownloadDelegate {

    weak var manager: OfflineManager?

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let response = downloadTask.response
        guard let manager else { return }
        Task { @MainActor in
            manager.moveIn(location, for: downloadTask, response: response)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let manager, let error else { return }
        let theTask = task
        Task { @MainActor in
            manager.fail(task: theTask)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let manager else { return }
        let theTask = downloadTask
        Task { @MainActor in
            manager.updateProgress(bytesWritten: totalBytesWritten, totalBytes: totalBytesExpectedToWrite, task: theTask)
        }
    }
}
