import Combine
import SwiftUI

/// 「怎么说」页：能听懂哪些口令，以及当场试一句。
///
/// 结构跟 PWA `#/say`：
///
/// 1. 说法卡（六种说法轮播，「看看会放什么」只走一遍找歌的路，不出声）
/// 2. 写一句试试（当场告诉算不算点歌）
/// 3. 例句分组
/// 4. 用哪个词开头都行
/// 5. 去哪里找
/// 6. 控制播放 / 这些还是小爱来
struct SayView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LibraryStore.shared

    @State private var guide: IntentGuide?
    @State private var wayIndex = 0
    @State private var hold = false
    @State private var isTrying = false
    @State private var wayResult: [String: RouteDecision] = [:]
    @State private var wayError: [String: String] = [:]

    @State private var talkText = ""
    @State private var reading: IntentReading?
    @State private var group = "song"

    @State private var verb = "播放"
    @State private var keptAt: [String: Int] = [:]

    private let tick = Timer.publish(every: 5.2, on: .main, in: .common).autoconnect()

    // MARK: 说法

    private struct Way: Identifiable {
        let key: String
        let name: String
        let parts: [Part]
        let note: String
        let song: SaySong?
        var id: String { key }
        var said: String { parts.map(\.text).joined() }
    }

    private struct Part {
        let text: String
        let role: String?
    }

    private struct SaySong {
        let title: String
        let artist: String
        let cover: String?
    }

    private var songs: [SaySong] {
        // 例子用你自己曲库里的歌，这样每一句都真的能说出口。
        var out: [SaySong] = []
        var seenArtists = Set<String>()
        let sayable = store.tracks.filter { track in
            isSayable(track.title, 2...8) && isSayable(track.artist, 2...12)
        }
        for track in sayable.sorted(by: { ($0.favorite == true ? 0 : 1, $0.title) < ($1.favorite == true ? 0 : 1, $1.title) }) {
            guard !seenArtists.contains(track.artist) else { continue }
            guard isSayable(track.artist, 2...4) else { continue }
            seenArtists.insert(track.artist)
            out.append(SaySong(title: track.title, artist: track.artist, cover: track.cover))
            if out.count == 3 { break }
        }
        return out
    }

    private func isSayable(_ text: String, _ range: ClosedRange<Int>) -> Bool {
        let count = text.count
        guard range.contains(count) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " "))
        return text.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private var ways: [Way] {
        let list = songs
        let a = list.count > 0 ? list[0] : SaySong(title: "晴天", artist: "周杰伦", cover: nil)
        let b = list.count > 1 ? list[1] : SaySong(title: "稻香", artist: "周杰伦", cover: nil)
        let c = list.count > 2 ? list[2] : SaySong(title: "后来", artist: "刘若英", cover: nil)
        return [
            Way(key: "full", name: "歌手和歌名",
                parts: [Part(text: "播放", role: "口令"), Part(text: a.artist, role: "歌手"), Part(text: "的", role: nil), Part(text: a.title, role: "歌名")],
                note: "最准的说法，同名歌也不会放错", song: a),
            Way(key: "title", name: "只说歌名",
                parts: [Part(text: "我想听", role: "口令"), Part(text: b.title, role: "歌名")],
                note: "好几位歌手都唱过时，先放公认的原唱；想听另一版就带上歌手", song: b),
            Way(key: "artist", name: "听一位歌手",
                parts: [Part(text: "播放", role: "口令"), Part(text: c.artist, role: "歌手"), Part(text: "的歌", role: nil)],
                note: "曲库里这位歌手的歌，随机一首接一首", song: c),
            Way(key: "any", name: "随便听听",
                parts: [Part(text: "随便放", role: "口令"), Part(text: "一首歌", role: nil)],
                note: "从曲库里随机挑一首", song: nil),
            Way(key: "list", name: "连着听",
                parts: [Part(text: "播放", role: "口令"), Part(text: "我的收藏", role: nil)],
                note: "连着放我的收藏；说「播放某某歌单」就播那个歌单", song: nil),
            Way(key: "control", name: "播放控制",
                parts: [Part(text: "下一首", role: "口令")],
                note: "暂停、继续由小爱自己做；连播时的上一首、下一首由我们换", song: nil),
        ]
    }

    private var currentWay: Way? {
        let list = ways
        guard !list.isEmpty else { return nil }
        return list[wayIndex % list.count]
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: TFHead.gap) {
                        HStack(spacing: 0) {
                            TFBackButton(title: "更多") { dismiss() }
                            Spacer(minLength: 0)
                        }
                        .frame(height: TFHead.bar)
                        TFPageTitle(text: "怎么说")
                    }
                    if let way = currentWay {
                        hero(way)
                    }

                    if let guide {
                        talk(guide)
                        openers(guide)
                        whereFrom
                        remote(guide)
                        kept(guide)
                    } else {
                        ProgressView("正在读口令表…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, TFHead.top)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task {
                await store.load()
                if guide == nil {
                    guide = try? await APIClient.shared.intentGuide()
                    if let first = guide?.verbs.first { verb = first }
                }
            }
            .onReceive(tick) { _ in
                guard !hold else { return }
                let count = ways.count
                guard count > 0 else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    wayIndex = (wayIndex + 1) % count
                }
            }
        }
        .tfScheme()
    }

    // MARK: 1 说法卡

    private func hero(_ way: Way) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                if let song = way.song, let cover = song.cover {
                    CoverImage(id: cover, size: .large, corner: 18, square: false)
                        .frame(maxWidth: .infinity)
                        .frame(height: 360)
                        .overlay(
                            LinearGradient(
                                colors: [.clear, TF.bg.opacity(0.55), TF.bg.opacity(0.92)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(TF.cardSolid)
                        .frame(height: 360)
                }

                VStack(spacing: 10) {
                    Text("小爱同学")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)

                    HStack(spacing: 0) {
                        ForEach(Array(way.parts.enumerated()), id: \.offset) { _, part in
                            VStack(spacing: 3) {
                                Text(part.text)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(part.role == "口令" ? TF.stone : TF.ink)
                                if let role = part.role {
                                    Text(role)
                                        .font(.system(size: 11))
                                        .foregroundStyle(TF.ink3)
                                } else {
                                    Text(" ")
                                        .font(.system(size: 11))
                                }
                            }
                        }
                    }

                    Text(resultText(way))
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)

                    HStack(spacing: 12) {
                        Button {
                            Task { await tryWay(way) }
                        } label: {
                            HStack(spacing: 6) {
                                if isTrying {
                                    ProgressView()
                                        .tint(TF.ink)
                                        .scaleEffect(0.8)
                                }
                                Text(isTrying ? "正在找" : "看看会放什么")
                                    .font(.system(size: 15, weight: .medium))
                            }
                            .foregroundStyle(TF.ink)
                            .padding(.horizontal, 20)
                            .frame(height: 44)
                            .background(TF.ink.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isTrying)

                        Text("不会出声")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                    }
                }
                .padding(.bottom, 18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(ways.enumerated()), id: \.element.id) { index, item in
                        Button {
                            hold = true
                            withAnimation(.easeInOut(duration: 0.2)) { wayIndex = index }
                        } label: {
                            Text(item.name)
                                .font(.system(size: 14, weight: index == wayIndex % ways.count ? .semibold : .regular))
                                .foregroundStyle(index == wayIndex % ways.count ? TF.ink : TF.ink3)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(TF.ink.opacity(index == wayIndex % ways.count ? 0.14 : 0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 12)
            }
        }
    }

    private func resultText(_ way: Way) -> String {
        if let error = wayError[way.key] { return error }
        if let route = wayResult[way.key] { return routeText(route) }
        return way.note
    }

    // MARK: 2 写一句试试

    private func talk(_ guide: IntentGuide) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("小爱同学，")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink2)
                TextField("写一句试试", text: $talkText)
                    .font(.system(size: 16))
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(TF.ink.opacity(0.10), in: Capsule())
            }

            if let reading, !talkText.trimmingCharacters(in: .whitespaces).isEmpty {
                let v = verdict(reading)
                Text(v.text)
                    .font(.system(size: 14))
                    .foregroundStyle(v.yes ? TF.ok : TF.ink2)
            } else {
                Text("算不算点歌，当场告诉你")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink3)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(groups, id: \.key) { item in
                        Button {
                            group = item.key
                        } label: {
                            Text(item.name)
                                .font(.system(size: 14, weight: item.key == group ? .semibold : .regular))
                                .foregroundStyle(item.key == group ? TF.ink : TF.ink3)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(TF.ink.opacity(item.key == group ? 0.14 : 0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(examples(guide).enumerated()), id: \.offset) { index, example in
                    Button {
                        talkText = example.say
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(example.say)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text(example.then)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < examples(guide).count - 1 {
                        Divider().overlay(TF.lineSoft)
                    }
                }
            }
        }
        .task(id: talkText) {
            let text = talkText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                reading = nil
                return
            }
            // 打字时别每个字都问一遍。
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            reading = try? await APIClient.shared.intentExplain(text)
        }
    }

    private struct ExampleGroup {
        let key: String
        let name: String
        let pick: (IntentExample) -> Bool
        let no: Bool
    }

    private var groups: [ExampleGroup] {
        [
            ExampleGroup(key: "song", name: "点一首", pick: { $0.kind == "song" }, no: false),
            ExampleGroup(key: "more", name: "歌手、随便听", pick: { $0.kind == "artist" || $0.kind == "random" }, no: false),
            ExampleGroup(key: "version", name: "换版本", pick: { $0.kind == "version" }, no: false),
            ExampleGroup(key: "list", name: "收藏和歌单连播", pick: { $0.kind == "list" }, no: false),
            ExampleGroup(key: "favorite", name: "加收藏、加歌单", pick: { $0.kind == "favorite" }, no: false),
            ExampleGroup(key: "no", name: "不算点歌", pick: { _ in true }, no: true),
        ]
    }

    private func examples(_ guide: IntentGuide) -> [IntentExample] {
        guard let item = groups.first(where: { $0.key == group }) else { return [] }
        let source = item.no ? guide.no : guide.yes
        return Array(source.filter(item.pick).prefix(9))
    }

    private func verdict(_ r: IntentReading) -> (yes: Bool, text: String) {
        switch r.why {
        case "song":
            if let artist = r.artist, !artist.isEmpty, let title = r.title {
                return (true, "点歌：\(artist)的《\(title)》")
            }
            return (true, "点歌：《\(r.title ?? "")》")
        case "artist":
            return (true, "点歌：\(r.artist ?? "")的歌，随机一首接一首")
        case "random":
            return (true, "点歌：随机一首")
        case "version":
            if let artist = r.artist, !artist.isEmpty {
                let tail = r.verb != nil ? "；没点过歌就放\(artist)的任意一首" : ""
                return (true, "接着上一首：换成\(artist)唱的\(tail)")
            }
            return (true, "接着上一首：换一位歌手唱的")
        case "list":
            if r.control == "favorites" { return (true, "连着放我的收藏") }
            if r.control == "album" {
                if let title = r.title { return (true, "连着放曲库里的专辑「\(title)」") }
                return (true, "连着放这首歌所在的专辑")
            }
            if let title = r.title { return (true, "连着放歌单「\(title)」") }
            return (true, "连着放歌单，有好几个时要说名字")
        case "favorite":
            if let control = r.control, control.hasPrefix("list_") {
                let action = control == "list_add" ? "加入" : "移出"
                let name = r.title.map { "「\($0)」" } ?? ""
                return (true, "放歌时说：\(action)歌单\(name)")
            }
            return (true, r.control == "remove" ? "放歌时说：移出收藏" : "放歌时说：加入收藏")
        case "control":
            let names = ["pause": "暂停", "resume": "继续", "stop": "停止", "next": "下一首", "previous": "上一首"]
            let name = r.control.flatMap { names[$0] } ?? "交给小爱"
            return (false, "播放控制：\(name)，小爱自己做")
        case "not_music":
            if let word = r.word, !word.isEmpty {
                return (false, "不是点歌：有「\(word)」，交给小爱")
            }
            return (false, "不是点歌，交给小爱")
        case "no_verb":
            return (false, "不是点歌：开头没有「播放」「我想听」这类词，交给小爱")
        default:
            return (false, "")
        }
    }

    // MARK: 4 用哪个词开头都行

    private func openers(_ guide: IntentGuide) -> some View {
        let song = songs.first ?? SaySong(title: "晴天", artist: "周杰伦", cover: nil)
        let n = max(0, guide.verbs.firstIndex(of: verb) ?? 0)
        let polite = guide.polite.isEmpty ? "" : guide.polite[n % guide.polite.count]
        let tail = guide.tails.isEmpty ? "" : guide.tails[n % guide.tails.count]
        return VStack(alignment: .leading, spacing: 12) {
            Text("用哪个词开头都行")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(TF.ink)

            Text("\(polite)\(verb)\(song.artist)的\(song.title)\(tail)")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(TF.ink)
                .padding(.vertical, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(guide.verbs, id: \.self) { item in
                        Button {
                            verb = item
                        } label: {
                            Text(item)
                                .font(.system(size: 15, weight: item == verb ? .semibold : .regular))
                                .foregroundStyle(item == verb ? TF.ink : TF.ink2)
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(TF.ink.opacity(item == verb ? 0.16 : 0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Text("灰色的说不说都行")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
        }
    }

    // MARK: 5 去哪里找

    private var whereFrom: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("去哪里找")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(TF.ink)
            VStack(spacing: 0) {
                whereRow(icon: "music.note", name: "你的曲库", note: "先放你收藏的，再看原唱")
                Divider().overlay(TF.lineSoft)
                whereRow(icon: "cloud", name: "线上", note: "曲库没有才问，只放免费完整版")
                Divider().overlay(TF.lineSoft)
                whereRow(icon: "waveform", name: "小爱", note: "都没找到，交给它")
            }
        }
    }

    private func whereRow(icon: String, name: String, note: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(TF.ink2)
                .frame(width: 34, height: 34)
                .background(TF.ink.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(TF.ink)
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
    }

    // MARK: 6 控制播放

    private func remote(_ guide: IntentGuide) -> some View {
        let keys = ["pause", "resume", "stop", "previous", "next"].filter { !(guide.controls[$0] ?? []).isEmpty }
        let icons = ["pause": "pause.fill", "resume": "play.fill", "stop": "stop.fill", "previous": "backward.fill", "next": "forward.fill"]
        return VStack(alignment: .leading, spacing: 12) {
            Text("控制播放，也用说的")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(TF.ink)
            VStack(spacing: 0) {
                ForEach(keys, id: \.self) { key in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icons[key] ?? "circle")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                            .frame(width: 34, height: 34)
                            .background(TF.ink.opacity(0.08), in: Circle())
                        Text((guide.controls[key] ?? []).joined(separator: "、"))
                            .font(.system(size: 15))
                            .foregroundStyle(TF.ink)
                            .padding(.vertical, 8)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: 7 这些还是小爱来

    private struct Shelf {
        let key: String
        let name: String
        let words: [String]
        let say: (String) -> String
    }

    private func shelves(_ guide: IntentGuide) -> [Shelf] {
        let all: [(String, String, [String], (String) -> String)] = [
            ("tell", "听人讲", ["新闻", "故事", "相声", "评书", "小说", "电台", "广播", "有声书", "播客", "笑话", "节目"], { "播放\($0)" }),
            ("sleep", "哄睡", ["雨声", "海浪声", "白噪音", "睡前"], { $0 == "睡前" ? "放点睡前音乐" : "放一下\($0)" }),
            ("learn", "学东西", ["古诗", "课文", "英语", "单词"], { "播放\($0)" }),
            ("watch", "看屏幕", ["电影", "电视", "视频", "动画片"], { "我要看\($0)" }),
            ("ask", "问和提醒", ["天气", "闹钟"], { $0 == "天气" ? "今天天气怎么样" : "定个七点的闹钟" }),
        ]
        let known = Set(all.flatMap { $0.2 })
        return all.enumerated().compactMap { index, item in
            var words = item.2.filter { guide.notMusic.contains($0) }
            // 服务端新增的放行词都归到第一组，别漏掉。
            if index == 0 {
                words += guide.notMusic.filter { !known.contains($0) }
            }
            guard !words.isEmpty else { return nil }
            return Shelf(key: item.0, name: item.1, words: words, say: item.3)
        }
    }

    private func kept(_ guide: IntentGuide) -> some View {
        let list = shelves(guide)
        return VStack(alignment: .leading, spacing: 12) {
            Text("这些还是小爱来")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(TF.ink)
            VStack(spacing: 0) {
                ForEach(list, id: \.key) { shelf in
                    let n = (keptAt[shelf.key] ?? 0) % shelf.words.count
                    Button {
                        keptAt[shelf.key] = n + 1
                    } label: {
                        HStack(spacing: 12) {
                            Text(shelf.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.ink)
                                .frame(width: 68, alignment: .leading)
                            Text(shelf.say(shelf.words[n]))
                                .font(.system(size: 15))
                                .foregroundStyle(TF.ink2)
                            Spacer(minLength: 0)
                            if shelf.words.count > 1 {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(TF.lineSoft)
                }
            }
            if let custom = guide.customNotMusic, !custom.isEmpty {
                Text("已自定义放行词：\(custom.joined(separator: "、"))（在「设置 → 语音与点歌 → 非音乐放行」里调整）")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            }
        }
    }

    // MARK: 动作

    private func tryWay(_ way: Way) async {
        hold = true
        isTrying = true
        do {
            let route = try await APIClient.shared.routeTry(way.said)
            wayResult[way.key] = route
            wayError[way.key] = nil
        } catch {
            wayError[way.key] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isTrying = false
    }

    private func routeText(_ route: RouteDecision) -> String {
        if route.decision == "native" {
            return "交给小爱" + (route.reason.map { "：\($0)" } ?? "")
        }
        let source = tfSourceLabel(route.source)
        let title = route.title ?? "（没定下歌名）"
        let artist = route.artist.map { "　\($0)" } ?? ""
        return "\(source)会放 \(title)\(artist)"
    }
}
