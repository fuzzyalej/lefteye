public struct SourceChanges: Equatable, Sendable {
    struct Segment: Equatable, Sendable {
        let old: Range<Int>
        let new: Range<Int>
    }

    private(set) var segments: [Segment] = []

    public init() {}

    mutating func record(_ inverse: [SourceEdit]) {
        var growth = 0
        let step = inverse.map { edit in
            let oldCount = edit.replacement.utf16.count
            let old = (edit.range.lowerBound - growth)..<(edit.range.lowerBound - growth + oldCount)
            growth += edit.range.count - oldCount
            return Segment(old: old, new: edit.range)
        }
        record(step: step)
    }

    mutating func record(step: [Segment]) {
        guard !step.isEmpty else { return }
        var result: [Segment] = []
        result.reserveCapacity(segments.count + step.count)
        var kept = 0
        var edit = 0
        var keptGrowth = 0
        var stepGrowth = 0
        while kept < segments.count || edit < step.count {
            let lower = min(
                kept < segments.count ? segments[kept].new.lowerBound : Int.max, edit < step.count ? step[edit].old.lowerBound : Int.max)
            let original = lower - keptGrowth
            let current = lower + stepGrowth
            var upper = lower
            while true {
                if kept < segments.count, segments[kept].new.lowerBound <= upper {
                    upper = max(upper, segments[kept].new.upperBound)
                    keptGrowth += segments[kept].new.count - segments[kept].old.count
                    kept += 1
                } else if edit < step.count, step[edit].old.lowerBound <= upper {
                    upper = max(upper, step[edit].old.upperBound)
                    stepGrowth += step[edit].new.count - step[edit].old.count
                    edit += 1
                } else {
                    break
                }
            }
            result.append(Segment(old: original..<(upper - keptGrowth), new: current..<(upper + stepGrowth)))
        }
        segments = result
    }
}
