import Foundation

/// An observation describes the raw reference as seen by the user.
/// A match is the command that should be sent instead. They are different data.
enum ColorCorrection {
    static func estimate(target: Int, observed: Int) -> Int {
        // A conservative inverse gain, not a colorimetric instrument. The offset prevents
        // a reported zero from requiring infinite gain. Do not add absent primaries.
        guard observed != target else { return target }
        let desired = [16, 8, 0].map { Double((target >> $0) & 255) }
        let seen = [16, 8, 0].map { Double((observed >> $0) & 255) }
        let corrected = zip(desired, seen).map { channel, reading in
            channel * sqrt((channel + 64) / (reading + 64))
        }
        let peak = corrected.max() ?? 0
        guard peak > 0 else { return 0 }
        let scale = (desired.max() ?? 0) / peak
        return corrected.reduce(0) { ($0 << 8) | Int(min(255, ($1 * scale).rounded())) }
    }
}
