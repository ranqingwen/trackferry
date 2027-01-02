import Foundation

// MARK: - 拼音搜索

/// 全拼、首字母都能命中的本地搜索（对齐安卓客户端的 `PinyinSearch`）。
///
/// 安卓那边背了一张小字典，iOS 这边直接用系统的 `CFStringTransform`
/// 把汉字转成无声调拼音，不用字典，任何汉字都能转。
///
/// 转换结果按原文缓存：排序几百首歌时同一个名字会被比较几十次，
/// 每次都 `CFStringTransform` 太慢（歌手页之前就是这里把主线程拖死的）。
enum TFPinyin {

    private static let lock = NSLock()
    private static var syllablesCache: [String: String] = [:]
    private static var fullCache: [String: String] = [:]
    private static var initialsCache: [String: String] = [:]

    private static func cached(_ table: inout [String: String], _ key: String, _ make: () -> String) -> String {
        lock.lock()
        if let hit = table[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        let value = make()
        lock.lock()
        if table.count > 20_000 { table.removeAll(keepingCapacity: true) }
        table[key] = value
        lock.unlock()
        return value
    }

    /// 小写 + 汉字转无声调拼音，音节之间留空格（首字母按音节取）。
    private static func syllables(_ text: String) -> String {
        cached(&syllablesCache, text) {
            let mutable = NSMutableString(string: text.lowercased())
            CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
            CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
            return mutable as String
        }
    }

    private static func keep(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber)
    }

    /// 全拼：只留 ASCII 字母和数字，空格、标点、转不出来的都丢掉。
    static func full(_ text: String) -> String {
        cached(&fullCache, text) {
            String(syllables(text).filter(keep))
        }
    }

    /// 首字母：每个音节取一个字母，数字原样保留。
    static func initials(_ text: String) -> String {
        cached(&initialsCache, text) {
            var out = ""
            var atWordStart = true
            for ch in syllables(text) {
                if keep(ch) {
                    if atWordStart {
                        out.append(ch.isNumber ? ch : Character(ch.lowercased()))
                        atWordStart = false
                    }
                } else {
                    // 空格和标点都是音节边界。
                    atWordStart = true
                }
            }
            return out
        }
    }

    /// 直接写、全拼、首字母三路都能命中才算找到。
    static func matches(_ target: String, query: String) -> Bool {
        let key = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty else { return true }
        let lower = target.lowercased()
        if lower.contains(key) { return true }
        if full(lower).contains(key) { return true }
        return initials(lower).contains(key)
    }

    /// 按拼音比大小：全拼比较，数字按数值大小（跟 PWA 的 pinyin collator 一样）；
    /// 全拼相同时退回原文比较，保证顺序稳定。
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = full(a), y = full(b)
        if x.isEmpty || y.isEmpty || x == y { return a.localizedStandardCompare(b) }
        let result = x.compare(y, options: [.numeric])
        return result == .orderedSame ? a.localizedStandardCompare(b) : result
    }

    /// 拼音升序。
    static func less(_ a: String, _ b: String) -> Bool {
        compare(a, b) == .orderedAscending
    }
}
