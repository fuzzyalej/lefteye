import Foundation

struct ColumnWidths {
    struct Column {
        let padding: CGFloat
        let longestWord: CGFloat
        let longestLine: CGFloat
    }

    struct Limits {
        let shortColumn: CGFloat
        let scrollingColumn: CGFloat
        let longWordShare: CGFloat
    }

    let widths: [CGFloat]

    var total: CGFloat { widths.reduce(0, +) }

    init(_ columns: [Column], available: CGFloat, limits: Limits) {
        let widest = columns.map { ($0.padding + $0.longestLine).roundedToHalf(.up) }
        let total = widest.reduce(0, +)
        guard total > available else {
            widths = total > 0 ? widest.map { $0 * available / total } : columns.map { _ in available / CGFloat(max(1, columns.count)) }
            return
        }
        let narrowest = Self.narrowest(columns, available, limits)
        guard narrowest.reduce(0, +) <= available else {
            widths = zip(columns, narrowest).map { column, narrowest in
                max(narrowest, column.padding + min(column.longestLine, limits.scrollingColumn))
            }
            return
        }
        let kept = zip(columns, narrowest).map { column, narrowest in
            column.longestLine <= limits.shortColumn ? (column.padding + column.longestLine).roundedToHalf(.up) : narrowest
        }
        widths = Self.share(available, from: kept.reduce(0, +) <= available ? kept : narrowest, upTo: widest)
    }

    private static func narrowest(_ columns: [Column], _ available: CGFloat, _ limits: Limits) -> [CGFloat] {
        let words = columns.map { ($0.padding + $0.longestWord).roundedToHalf(.up) }
        let total = words.reduce(0, +)
        return words.map { word in
            word <= available - (total - word) ? word : min(word, available * limits.longWordShare)
        }
    }

    private static func share(_ available: CGFloat, from lowest: [CGFloat], upTo highest: [CGFloat]) -> [CGFloat] {
        var widths = lowest
        var open = Set(lowest.indices)
        while !open.isEmpty {
            let fixed = widths.indices.reduce(0) { open.contains($1) ? $0 : $0 + widths[$1] }
            let scale = (available - fixed) / open.reduce(0) { $0 + highest[$1] }
            let tooNarrow = open.filter { highest[$0] * scale < lowest[$0] }
            guard !tooNarrow.isEmpty else {
                for column in open { widths[column] = highest[column] * scale }
                break
            }
            for column in tooNarrow { widths[column] = lowest[column] }
            open.subtract(tooNarrow)
        }
        return widths
    }
}
