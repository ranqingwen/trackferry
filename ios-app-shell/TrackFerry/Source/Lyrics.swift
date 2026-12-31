import Foundation

/// 一句歌词：什么时候开始唱、唱的是什么。
///
/// `end` 是「这一句唱到这儿就停了」——LRC 里用一个只有时间、没有文字的行表示
/// （间奏就是这么标的）。有了它，间奏时锁屏上就不会一直挂着一句早就唱完的词。
struct LyricLine {
    var at: Double          // 秒，已经减过全局偏移
    var text: String
    var end: Double?
}

/// LRC 的解析与「此刻唱到哪一句」。
///
/// 规则照抄网页那一份（`web/src/lyrics.ts` 的 `parseLRC`），因为锁屏上要显示的
/// 就是屏幕上滚动的那一句，两边不能差半句：
///   · `[offset:±毫秒]` 是整首的偏移，取最后一条，限 ±60 秒；
///   · 一行可以带多个时间标签，都要算；
///   · 只有时间没有文字的行，是「这句唱完了」的标记；
///   · 同一时刻的多行合并成一句（有的歌词把译文单独一行）。
enum Lyrics {

    /// 解析一份 LRC。没有时间标签的（整首纯文本歌词）返回空数组——那种给不了时间轴。
    static func parse(_ text: String) -> [LyricLine] {
        let rows = text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .components(separatedBy: .newlines)

        // [offset:±ms]：有的播放器写 +，有的不写。取最后一条。
        var shift = 0.0
        let offsetRE = try? NSRegularExpression(pattern: #"^\s*\[offset:\s*([+-]?\d{1,7})\s*\]"#,
                                                options: [.caseInsensitive])
        for row in rows {
            guard let re = offsetRE else { break }
            let range = NSRange(row.startIndex..<row.endIndex, in: row)
            guard let m = re.firstMatch(in: row, options: [], range: range),
                  m.numberOfRanges > 1,
                  let v = Double((row as NSString).substring(with: m.range(at: 1))) else { continue }
            shift = v
        }
        shift = max(-60000, min(60000, shift))

        let timeRE = try? NSRegularExpression(pattern: #"\[(\d{1,4}):([0-5]?\d)(?:[.:](\d{1,3}))?\]"#)
        let markRE = try? NSRegularExpression(pattern: #"\[(?:\d+:[\d.:]+|[a-z]+:[^\]]*)\]|<\d+:[\d.:]+>"#,
                                              options: [.caseInsensitive])
        guard let timeRE, let markRE else { return [] }

        var lines: [LyricLine] = []
        var ends: [Double] = []

        for row in rows {
            let ns = row as NSString
            let full = NSRange(location: 0, length: ns.length)
            let times = timeRE.matches(in: row, options: [], range: full)
            guard !times.isEmpty else { continue }

            // 文字：把时间标签和 <mm:ss> 这类标记都去掉。
            let spoken = markRE.stringByReplacingMatches(in: row, options: [], range: full, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            for t in times {
                guard let minute = Double(ns.substring(with: t.range(at: 1))),
                      let second = Double(ns.substring(with: t.range(at: 2))) else { continue }
                var fraction = 0.0
                if t.numberOfRanges > 3, t.range(at: 3).location != NSNotFound {
                    let raw = ns.substring(with: t.range(at: 3))
                    // [mm:ss.5] 是半秒，[mm:ss.50] 是 500 毫秒，[mm:ss.500] 是 500 毫秒。
                    fraction = Double(raw).map { raw.count == 1 ? $0 * 100 : (raw.count == 2 ? $0 * 10 : $0) } ?? 0
                }
                let at = minute * 60000 + second * 1000 + fraction - shift
                let seconds = at / 1000
                if spoken.isEmpty { ends.append(seconds) } else { lines.append(LyricLine(at: seconds, text: spoken, end: nil)) }
            }
        }

        // 按时间排好，同一时刻的词合成一句（原文 + 译文）。
        lines.sort { $0.at < $1.at }
        var merged: [LyricLine] = []
        for line in lines {
            if let last = merged.last, abs(last.at - line.at) < 0.001 {
                if !merged[merged.count - 1].text.components(separatedBy: "\n").contains(line.text) {
                    merged[merged.count - 1].text += "\n" + line.text
                }
            } else {
                merged.append(line)
            }
        }

        // 每一句的结束时刻：它之后最近的那个「空行标记」，且不能超过下一句的开始。
        ends.sort()
        for i in merged.indices {
            let next = i + 1 < merged.count ? merged[i + 1].at : Double.infinity
            if let end = ends.first(where: { $0 > merged[i].at && $0 <= next }), end < next {
                merged[i].end = end
            }
        }
        return merged
    }

    /// 这一刻该显示哪一句。间奏（上一句已经标记唱完）不显示。
    static func line(in lines: [LyricLine], at seconds: Double) -> String? {
        guard !lines.isEmpty, seconds.isFinite else { return nil }
        // 最后一句还没开始唱：锁屏上不要提前露出下一句。
        guard let first = lines.first, seconds >= first.at else { return nil }

        var low = 0, high = lines.count - 1, hit = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].at <= seconds {
                hit = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        let line = lines[hit]
        if let end = line.end, seconds >= end { return nil }
        return line.text
    }
}
