import Foundation

enum LoomListAnchor {
    static func stable(_ ranks: [Int?]) -> Int? {
        var at: [Int] = []
        var v: [Int] = []
        at.reserveCapacity(ranks.count)
        v.reserveCapacity(ranks.count)
        for (i, r) in ranks.enumerated() {
            if let r = r {
                at.append(i)
                v.append(r)
            }
        }
        let n = v.count
        guard n > 0 else { return nil }
        if n == 1 { return at[0] }
        var increasing = true
        for i in 1..<n where v[i] <= v[i - 1] {
            increasing = false
            break
        }
        if increasing { return at[0] }
        var ending = [Int](repeating: 1, count: n)
        var starting = [Int](repeating: 1, count: n)
        for i in 0..<n {
            for j in 0..<i where v[j] < v[i] && ending[j] + 1 > ending[i] { ending[i] = ending[j] + 1 }
        }
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in (i + 1)..<n where v[j] > v[i] && starting[j] + 1 > starting[i] { starting[i] = starting[j] + 1 }
        }
        let best = ending.max() ?? 1
        for i in 0..<n where ending[i] + starting[i] - 1 == best { return at[i] }
        return at[0]
    }
}
