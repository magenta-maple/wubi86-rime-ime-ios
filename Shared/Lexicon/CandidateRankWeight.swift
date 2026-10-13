import Foundation

// 按幅度 5 或 10，算被拖动候选要写成的权重。与 macOS 同一套规则。
enum CandidateRankWeight {
    // weights 是当前列表从上到下的权重。to 是松手时的目标行号。
    // 上移：比目标位置下方那条高一个幅度；下移：比目标位置上方那条低一个幅度。
    // 两边的空隙比幅度小（常见于权重相同）时，仍按这个幅度跨过邻项。
    static func placed(weights: [Int], from: Int, to: Int, step: Int) -> Int? {
        guard weights.indices.contains(from), from != to, step > 0 else { return nil }
        var others = weights
        others.remove(at: from)
        guard !others.isEmpty else { return nil }
        let dest = min(max(0, to), others.count)
        if dest == 0 {
            return others[0] + step
        }
        if dest >= others.count {
            return others[others.count - 1] - step
        }
        let above = others[dest - 1]
        let below = others[dest]
        if above - step > below {
            return above - step
        }
        if below + step < above {
            return below + step
        }
        if to < from {
            return below + step
        }
        return above - step
    }

    // 权重大于它的排在前面；权重相同的排在它后面。
    static func index(for weight: Int, among others: [Int]) -> Int {
        others.filter { $0 > weight }.count
    }
}
