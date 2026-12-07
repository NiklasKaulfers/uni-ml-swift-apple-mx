/// Turns a raw class (folder) name into a readable label for display.
///
/// The raw name stays the identity everywhere (ignore/include, training labels, saved model);
/// only what the user reads goes through `display(_:)`.
///
/// Rules:
/// 1. `_` and `-` become spaces, and runs of whitespace collapse to one space (ends trimmed).
/// 2. A word gets an uppercase first letter only if it is a plain word that is entirely
///    lowercase: letters only, no digits or punctuation, so `km/h` and `50km` are kept.
///    Words that already contain capitals (`iPhone`, `STOP`) are left alone.
/// 3. A name made only of digits is returned unchanged, as is a name with no words in it.
///
/// Examples:
///
///     display("speed_limit_50")    // "Speed Limit 50"
///     display("stop")              // "Stop"
///     display("no-entry")          // "No Entry"
///     display("30_km/h")           // "30 km/h"        (the unit is not a plain word)
///     display("  turn__left ")     // "Turn Left"
///     display("end_of_no_passing") // "End Of No Passing"  (no small-word exceptions)
///     display("STOP")              // "STOP"
///     display("iPhone")            // "iPhone"
///     display("2024")              // "2024"
nonisolated enum ClassNameFormatter {
    /// The display form of `raw`. See the type documentation for the rules.
    static func display(_ raw: String) -> String {
        guard !raw.allSatisfy(\.isNumber) else { return raw }
        let words = raw.split { $0 == "_" || $0 == "-" || $0.isWhitespace }
        guard !words.isEmpty else { return raw }
        return words.map { capitalizedIfPlain($0) }.joined(separator: " ")
    }

    /// Uppercases the first letter of `word` when it is made of lowercase letters only.
    private static func capitalizedIfPlain(_ word: Substring) -> String {
        guard word.allSatisfy({ $0.isLetter && $0.isLowercase }), let first = word.first else {
            return String(word)
        }
        return first.uppercased() + word.dropFirst()
    }
}
