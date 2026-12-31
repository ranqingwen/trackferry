import Foundation
import SwiftUI

/// 全量曲库的一份共享镜像。
///
/// 曲库页、搜索页、专辑/歌手详情都从它取数：整份曲库同步一次要几秒，
/// 每个页面各拉一遍既慢又容易把服务器打满，所以只拉一次、大家共用。
@MainActor
final class LibraryStore: ObservableObject {

    static let shared = LibraryStore()

    @Published private(set) var snapshot: LibrarySnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var errorText: String?

    private var task: Task<Void, Never>?

    private init() {}

    /// 已经在拉就复用那个任务；`force` 为真时强制重拉。
    func load(force: Bool = false) async {
        if !force, snapshot != nil { return }
        if let task, !force {
            await task.value
            return
        }
        let work = Task { await perform() }
        task = work
        await work.value
        task = nil
    }

    private func perform() async {
        isLoading = true
        errorText = nil
        do {
            snapshot = try await APIClient.shared.fetchFullLibrary()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let apiError = error as? APIError, case .unauthorized = apiError {
                APIClient.shared.logout()
                NotificationCenter.default.post(name: .trackFerrySignedOut, object: nil)
            }
        }
        isLoading = false
    }

    // MARK: 取数

    var tracks: [Song] { snapshot?.tracks ?? [] }
    var albums: [Album] { snapshot?.albums ?? [] }
    var artists: [Artist] { snapshot?.artists ?? [] }

    func songs(ofAlbum id: String) -> [Song] {
        tracks
            .filter { $0.albumId == id }
            .sorted { ($0.discNo ?? 0, $0.trackNo ?? 0) < ($1.discNo ?? 0, $1.trackNo ?? 0) }
    }

    func songs(ofArtist name: String) -> [Song] {
        tracks.filter { $0.artist == name }
    }

    func album(id: String) -> Album? {
        albums.first { $0.id == id }
    }
}
