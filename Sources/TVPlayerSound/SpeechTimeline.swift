import Foundation

/// How sure the classifier is, from 0 to 1.
struct SoundKinds {
    var speech: Float, music: Float, laughter: Float
}

/// Everything read of a video so far, and the gains that follow from it.
///
/// The values below were tuned on 93 recordings with known speakers: they halve the difference between turns, and add
/// less than 10 dB of movement a minute within them.
struct SpeechTimeline {
    /// In seconds.
    static let frame = 0.01
    static let second = 100
    /// A change hardly matters to the gains this far away.
    private static let reach = 60 * second
    private static let framesPerKind = 10

    /// Energy by BS.1770. Not a number where nothing was read.
    private var levels: [Float] = []
    private var kinds: [SoundKinds?] = []
    /// The last classified moment of the stretch being read.
    private var lastKind = 0

    // MARK: - Reading

    mutating func set(_ values: [Float], from first: Int) {
        let end = first + values.count
        if levels.count < end { levels += Array(repeating: .nan, count: end - levels.count) }
        for i in max(0, first)..<max(0, end) { levels[i] = values[i - first] }
        // Where two stretches meet within a frame, neither fills it.
        for i in [first - 1, end] where i > 0 && i + 1 < levels.count
            && levels[i].isNaN && !levels[i - 1].isNaN { levels[i] = levels[i + 1] }
    }

    /// - Parameter isFirst: Whether it begins a stretch, whose start it then covers too.
    mutating func set(_ value: SoundKinds, at time: Double, isFirst: Bool) {
        let place = max(0, Int(time / Self.frame) / Self.framesPerKind)
        let from = isFirst ? max(0, place - Self.second / Self.framesPerKind) : min(lastKind, place)
        if kinds.count <= place { kinds += Array(repeating: nil, count: place + 1 - kinds.count) }
        let last = isFirst ? value : kinds[from] ?? value
        for i in from...place {
            let share = place == from ? 1 : Float(i - from) / Float(place - from)
            kinds[i] = SoundKinds(speech: last.speech + (value.speech - last.speech) * share,
                                  music: last.music + (value.music - last.music) * share,
                                  laughter: last.laughter + (value.laughter - last.laughter) * share)
        }
        lastKind = place
    }

    /// The end of what was read isn't classified yet.
    mutating func holdKinds(in frames: Range<Int>) {
        guard !frames.isEmpty else { return }
        let end = (frames.upperBound - 1) / Self.framesPerKind + 1
        if kinds.count < end { kinds += Array(repeating: nil, count: end - kinds.count) }
        guard lastKind < end, frames.lowerBound / Self.framesPerKind - lastKind < Self.second / Self.framesPerKind else { return }
        for i in lastKind..<end { kinds[i] = kinds[lastKind] }
    }

    func isKnown(_ frame: Int) -> Bool { frame < levels.count && !levels[frame].isNaN }

    /// What was read, in parts of up to a minute.
    func minutes() -> [Range<Int>] {
        var parts: [Range<Int>] = [], start: Int?
        for i in 0...levels.count {
            let isKnown = isKnown(i)
            if let first = start, !isKnown || i - first == Self.reach {
                parts.append(first..<i)
                start = nil
            }
            if start == nil, isKnown { start = i }
        }
        return parts
    }

    /// The integrated loudness of what was read, in LUFS.
    func loudness() -> Double? { Self.loudness(of: levels) }

    private static func loudness(of levels: some RandomAccessCollection<Float>) -> Double? {
        var blocks: [Double] = [], sum = 0.0, count = 0
        var tenths: [Double] = []
        for level in levels {
            // A gap ends the block.
            if level.isNaN { tenths = []; sum = 0; count = 0; continue }
            sum += Double(level)
            count += 1
            guard count == second / 10 else { continue }
            tenths.append(sum / Double(count))
            sum = 0
            count = 0
            if tenths.count > 4 { tenths.removeFirst() }
            if tenths.count == 4 { blocks.append(tenths.reduce(0, +) / 4) }
        }
        let audible = blocks.filter { decibels($0) > -70 }
        guard !audible.isEmpty else { return nil }
        let gate = audible.reduce(0, +) / Double(audible.count) / 10
        let loud = audible.filter { $0 > gate }
        return decibels(loud.reduce(0, +) / Double(loud.count))
    }

    private static func decibels(_ energy: Double) -> Double { -0.691 + 10 * log10(max(energy, 1e-12)) }

    // MARK: - Gains

    /// The gains for some frames that were read, and for those before and after that they change.
    func gains(around frames: Range<Int>, target: Double) -> GainCurve.Piece {
        var known = frames
        while known.lowerBound > max(0, frames.lowerBound - 2 * Self.reach), !levels[known.lowerBound - 1].isNaN {
            known = known.lowerBound - 1..<known.upperBound
        }
        while known.upperBound < min(levels.count, frames.upperBound + 2 * Self.reach), !levels[known.upperBound].isNaN {
            known = known.lowerBound..<known.upperBound + 1
        }
        let gains = gains(of: known, target: target)
        let start = max(known.lowerBound, frames.lowerBound - Self.reach), end = min(known.upperBound, frames.upperBound + Self.reach)
        return GainCurve.Piece(start: start, gains: Array(gains[start - known.lowerBound..<end - known.lowerBound]),
                               continues: (start > known.lowerBound, end < known.upperBound))
    }

    /// A few syllables or a sentence, between two dips in level.
    private struct Phrase {
        var frames: Range<Int>
        var loudness: Double
        var seconds: Double { max(0.2, Double(frames.count) * SpeechTimeline.frame) }
    }

    /// Phrases played with one gain.
    private struct Turn {
        var frames: Range<Int>
        var gain: Float
    }

    private func gains(of frames: Range<Int>, target: Double) -> [Float] {
        let phrases = phrases(in: frames)
        guard !phrases.isEmpty else { return Array(repeating: 0, count: frames.count) }
        return curve(for: turns(phrases, target: target), in: frames)
    }

    /// Cuts the sound at every dip in level, and keeps the parts that are speech.
    private func phrases(in frames: Range<Int>) -> [Phrase] {
        let level = smoothedLevels(in: frames)
        var cuts = [0], isFalling = false, highest = level[0], lowest = level[0], place = 0
        let dip: Float = 9
        for (i, value) in level.enumerated() {
            if isFalling {
                if value < lowest { (lowest, place) = (value, i) }
                if value > lowest + dip {
                    cuts.append(place)
                    (isFalling, highest) = (false, value)
                }
            } else {
                highest = max(highest, value)
                if value < highest - dip { (isFalling, lowest, place) = (true, value, i) }
            }
        }
        cuts.append(level.count)

        var parts: [(frames: Range<Int>, top: Float)] = []
        for (start, end) in zip(cuts, cuts.dropFirst()) where end - start >= 5 {
            let top = level[start..<end].max()!
            let first = level[start..<end].firstIndex { $0 > top - 12 }!, last = level[start..<end].lastIndex { $0 > top - 12 }!
            // Syllables of one voice.
            if let before = parts.last, last + 1 - before.frames.lowerBound <= 60, first - before.frames.upperBound < 12,
               abs(top - before.top) < 10 {
                parts[parts.count - 1] = (before.frames.lowerBound..<last + 1, max(top, before.top))
            } else {
                parts.append((first..<last + 1, top))
            }
        }

        let found = parts.compactMap { part -> Phrase? in
            let frames = part.frames.lowerBound + frames.lowerBound..<part.frames.upperBound + frames.lowerBound
            let kind = kind(of: frames)
            guard kind.speech >= 0.5, kind.speech >= kind.music, kind.laughter <= 0.6 else { return nil }
            let mean = energy(levels[frames]), loud = levels[frames].filter { Double($0) > mean / 30 }
            let loudness = Self.decibels(energy(loud[...]))
            return loudness < -55 ? nil : Phrase(frames: frames, loudness: loudness)
        }
        return found.indices.filter { !isBreath($0, among: found) }.map { found[$0] }
    }

    private func smoothedLevels(in frames: Range<Int>) -> [Float] {
        frames.map { i in
            let near = levels[max(frames.lowerBound, i - 2)..<min(frames.upperBound, i + 3)]
            return Float(Self.decibels(energy(near)))
        }
    }

    private func energy(_ levels: ArraySlice<Float>) -> Double {
        levels.reduce(0) { $0 + Double($1) } / Double(max(1, levels.count))
    }

    private func kind(of frames: Range<Int>) -> SoundKinds {
        let slots = frames.lowerBound / Self.framesPerKind...(frames.upperBound - 1) / Self.framesPerKind
        var sum = SoundKinds(speech: 0, music: 0, laughter: 0)
        for slot in slots {
            guard slot < kinds.count, let kind = kinds[slot] else { continue }
            sum.speech += kind.speech
            sum.music += kind.music
            sum.laughter += kind.laughter
        }
        let count = Float(slots.count)
        return SoundKinds(speech: sum.speech / count, music: sum.music / count, laughter: sum.laughter / count)
    }

    /// Short and far below the speech around it.
    private func isBreath(_ index: Int, among phrases: [Phrase]) -> Bool {
        let phrase = phrases[index]
        guard phrase.frames.count <= 50 else { return false }
        var sum = 0.0, seconds = 0.0
        for i in max(0, index - 25)..<min(phrases.count, index + 26)
        where i != index && abs(phrases[i].frames.lowerBound - phrase.frames.lowerBound) < 4 * Self.second {
            sum += phrases[i].loudness * phrases[i].seconds
            seconds += phrases[i].seconds
        }
        return seconds > 0 && phrase.loudness <= sum / seconds - 14
    }

    /// Groups phrases of about the same level, by the cheapest of all ways to do it: what a phrase differs from its
    /// group's level costs its square for every second, and each change of level has a price.
    private func turns(_ phrases: [Phrase], target: Double) -> [Turn] {
        let lowest = phrases.map(\.loudness).min()!.rounded(.down), highest = phrases.map(\.loudness).max()!.rounded(.up)
        let choices = Array(stride(from: lowest, through: highest, by: 0.5))
        var costs = [Double](repeating: 0, count: choices.count)
        var origins: [[Int]] = []
        for (i, phrase) in phrases.enumerated() {
            if i > 0 {
                let gap = Double(phrase.frames.lowerBound - phrases[i - 1].frames.upperBound) * Self.frame
                // In a short gap, a change would be heard.
                let price = gap > 4 ? 11 : gap >= 0.25 ? 22 : 22 + 33 * (1 - gap / 0.25)
                let best = costs.indices.min { costs[$0] < costs[$1] }!, changed = costs[best] + price
                origins.append(costs.indices.map { costs[$0] <= changed ? $0 : best })
                costs = costs.map { min($0, changed) }
            }
            for (k, choice) in choices.enumerated() {
                let above = phrase.loudness - choice
                // Something short and quiet may stay quiet. Something loud must never be raised with a quiet group.
                costs[k] += phrase.seconds * (above > 0 ? 1.5 * above * above : min(above * above, 49))
            }
        }
        var choice = costs.indices.min { costs[$0] < costs[$1] }!, path = [choice]
        for origin in origins.reversed() {
            choice = origin[choice]
            path.append(choice)
        }
        path.reverse()

        var turns: [Turn] = [], start = 0
        for i in 1...phrases.count where i == phrases.count || path[i] != path[start] {
            let group = phrases[start..<i]
            let energy = group.reduce(0) { $0 + $1.seconds * pow(10, $1.loudness / 10) } / group.reduce(0) { $0 + $1.seconds }
            // A phrase's own pauses, which integrated loudness leaves out, take 1 dB off its loudness.
            let gain = Float(min(max(target - 10 * log10(energy) + 1, -12), 12))
            var first = start
            // Whatever is in a long gap keeps its own level.
            for next in start + 1..<i + 1 where next == i || phrases[next].frames.lowerBound - phrases[next - 1].frames.upperBound >= Self.longGap {
                turns.append(Turn(frames: phrases[first].frames.lowerBound..<phrases[next - 1].frames.upperBound, gain: gain))
                first = next
            }
            start = i
        }
        return turns
    }

    private static let longGap = 120

    /// One gain for each turn. In a gap it is the lower of the two around it, so a pause is never raised for the next
    /// speaker: it falls soon after the last word, and rises just before the next.
    private func curve(for turns: [Turn], in frames: Range<Int>) -> [Float] {
        var points: [(frame: Int, gain: Float)] = []
        let first = turns[0], last = turns.last!
        if first.frames.lowerBound - frames.lowerBound >= Self.longGap {
            let rest = restingGain(in: frames.lowerBound..<first.frames.lowerBound, 0, 0)
            points += [(frames.lowerBound, rest), (first.frames.lowerBound - 33, rest), (first.frames.lowerBound - 3, first.gain)]
        } else {
            points.append((frames.lowerBound, first.gain))
        }
        points.append((first.frames.upperBound, first.gain))
        for (before, after) in zip(turns, turns.dropFirst()) {
            let end = before.frames.upperBound, start = after.frames.lowerBound, gap = start - end
            if gap >= Self.longGap {
                let rest = restingGain(in: end..<start, before.gain, after.gain)
                points += [(end + 12, before.gain), (end + 12 + min(gap / 3, 60), rest), (start - 3 - min(gap / 3, 30), rest), (start - 3, after.gain)]
            } else if after.gain >= before.gain {
                points += [(start - 3 - min(max(gap - 3, 4), 30), before.gain), (start - 3, after.gain)]
            } else {
                let fall = end + min(12, gap / 3)
                points += [(fall, before.gain), (fall + min(max(start - fall - 2, 3), 40), after.gain)]
            }
            points.append((after.frames.upperBound, after.gain))
        }
        let end = last.frames.upperBound
        if frames.upperBound - end >= Self.longGap {
            points += [(end + 12, last.gain), (end + 72, restingGain(in: end..<frames.upperBound, last.gain, 0))]
        }

        var gains: [Float] = []
        gains.reserveCapacity(frames.count)
        var from = points[0]
        for point in points.dropFirst() {
            // In a very short gap, one point can come before the last.
            guard point.frame > from.frame else {
                from.gain = point.gain
                continue
            }
            for i in max(from.frame, frames.lowerBound + gains.count)..<max(point.frame, frames.lowerBound + gains.count) {
                gains.append(from.gain + (point.gain - from.gain) * Float(i - from.frame) / Float(point.frame - from.frame))
            }
            from = point
        }
        if gains.count < frames.count { gains += Array(repeating: from.gain, count: frames.count - gains.count) }
        return Array(gains.prefix(frames.count))
    }

    /// The gain of a long stretch without speech, between two gains. Music plays as it is.
    private func restingGain(in frames: Range<Int>, _ before: Float, _ after: Float) -> Float {
        kind(of: frames).music >= 0.5 ? 0 : min(0, before, after)
    }
}
