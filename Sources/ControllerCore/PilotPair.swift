/// 双方预先约定四组保留键的次序。每组只用一次，身份仍由两端各自核实。
public struct PilotPair: Sendable {
    private let permutation: [Int]
    private var started: UInt64?
    private var first: Int?
    private var doubled = false
    private var inbox = Pilot.Inbox()
    public var count: Int { inbox.count }

    public init?(_ value: String) {
        guard value.utf8.count == 4, Set(value.utf8) == Set("1234".utf8) else { return nil }
        permutation = value.utf8.map { Int($0) - 49 }
    }

    public func keys(_ action: Int) -> [Int] {
        precondition((13...20).contains(action))
        let base = 13 + 2 * permutation[(action - 13) / 2]
        let bit = (action - 13) % 2
        return [base + bit, base + bit, base + 1 - bit]
    }

    public mutating func cancel() {
        first = nil
        started = nil
        doubled = false
    }

    public mutating func accept(_ code: Int, at now: UInt64) -> ShortcutRouter.Intent? {
        guard count < 4, (13...20).contains(code), (code - 13) / 2 == permutation[count] else {
            cancel()
            return nil
        }
        guard let first, let started else {
            first = code
            started = now
            return nil
        }
        guard now >= started, now - started <= 400 else { cancel(); return nil }
        if !doubled, code == first { doubled = true; return nil }
        defer { cancel() }
        guard doubled, code != first else { return nil }
        return inbox.receive(13 + count * 2 + (first - 13) % 2, trusted: true)
    }
}
