import Foundation

/// Kubernetes writes amounts of CPU and memory in one common form: a number
/// with a unit of 1000 (n, u, m, k, M, G, T, P, E), a unit of 1024 (Ki, Mi,
/// Gi, Ti, Pi, Ei), an exponent (1e9, 1E9), or nothing at all.
///
/// Read here once and exactly. There were two readers before; neither knew
/// Ti, "0.5" or an exponent, and both took M and G for Mi and Gi, so a node or
/// a limit written that way counted as zero or as too much.
enum Quantity {
    /// The amount in its plain unit (cores, bytes); nil if it isn't one.
    static func parse(_ text: String) -> Decimal? {
        let digits = text.prefix { "0123456789.+-".contains($0) }
        guard digits.contains(where: \.isWholeNumber), digits.filter({ $0 == "." }).count <= 1,
              !digits.dropFirst().contains(where: { $0 == "+" || $0 == "-" }),
              let number = Decimal(string: String(digits), locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        let unit = String(text.dropFirst(digits.count))
        if let power = binary[unit] { return number * pow(Decimal(1024), power) }
        if let power = decimal[unit] { return scaled(number, power) }
        // "E" alone is exa; with a whole number behind it, an exponent.
        guard unit.first == "e" || unit.first == "E", let power = Int(unit.dropFirst()), abs(power) <= 30 else { return nil }
        return scaled(number, power)
    }

    private static let binary = ["Ki": 1, "Mi": 2, "Gi": 3, "Ti": 4, "Pi": 5, "Ei": 6]
    private static let decimal = ["n": -9, "u": -6, "m": -3, "": 0, "k": 3, "M": 6, "G": 9, "T": 12, "P": 15, "E": 18]

    private static func scaled(_ number: Decimal, _ power: Int) -> Decimal {
        number * Decimal(sign: .plus, exponent: power, significand: 1)
    }

    /// Whole thousandths of a core; 0 for text that isn't an amount.
    static func millicores(_ text: String) -> Int { whole(parse(text).map { $0 * 1000 }) }

    /// Whole KiB, the unit the metrics server answers in.
    static func kibibytes(_ text: String) -> Int { whole(parse(text).map { $0 / 1024 }) }

    /// Part of a whole in percent, nil without a whole. Not in Int, where a
    /// hundred times a very large amount would stop the app.
    static func percent(_ part: Int, of whole: Int) -> Int? {
        guard whole > 0 else { return nil }
        return Int(min(1_000_000, max(0, Double(part) / Double(whole) * 100 + 1e-9)))
    }

    /// Rounded down, never below zero, and never so large that a sum over all
    /// pods could overflow.
    private static func whole(_ value: Decimal?) -> Int {
        guard var value, !value.isNaN, value > 0 else { return 0 }
        if value > 1_000_000_000_000_000 * 100 { return 100_000_000_000_000_000 }
        var down = Decimal()
        NSDecimalRound(&down, &value, 0, .down)
        return NSDecimalNumber(decimal: down).intValue
    }
}
