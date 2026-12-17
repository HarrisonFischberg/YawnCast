import Foundation

public enum SeekMath {
    /// Clamps a target time into `0...duration` (upper bound only when duration is known).
    public static func clamp(_ time: TimeInterval, duration: TimeInterval?) -> TimeInterval {
        guard time.isFinite else { return 0 }
        var t = max(0, time)
        if let duration, duration.isFinite, duration > 0 { t = min(t, duration) }
        return t
    }

    public static func skip(from time: TimeInterval, by delta: TimeInterval, duration: TimeInterval?) -> TimeInterval {
        clamp(time + delta, duration: duration)
    }

    /// Where to start an episode: the saved position, or the beginning when
    /// it was finished or inside the completion window.
    public static func resumeTime(saved: PlaybackPosition?, duration: TimeInterval?) -> TimeInterval {
        guard let saved, !saved.completed else { return 0 }
        let total = duration ?? saved.duration
        if isFinished(position: saved.seconds, duration: total) { return 0 }
        return clamp(saved.seconds, duration: total)
    }

    /// Playable seconds remaining, or nil when the duration is unknown.
    public static func remaining(position: TimeInterval, duration: TimeInterval?) -> TimeInterval? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        return max(0, duration - clamp(position, duration: duration))
    }

    /// Treat the last 15 seconds as finished, capped at 10% for shorter episodes.
    public static func isFinished(position: TimeInterval, duration: TimeInterval?) -> Bool {
        guard let duration, duration.isFinite, duration > 0 else { return false }
        return position.isFinite && position > 0 && position >= duration - min(15, duration * 0.1)
    }
}

public enum TimeFormat {
    /// `12:03`, `1:02:03`.
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(exactly: max(0, seconds).rounded(.down)) ?? 0
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%lld:%02d:%02d", Int64(h), m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// `-12:03`.
    public static func remaining(_ seconds: TimeInterval) -> String {
        "-" + clock(seconds.rounded(.up))
    }

    /// `1 hr 5 min`, `42 min`, `45 sec`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(exactly: max(0, seconds).rounded()) ?? 0
        if s < 60 { return "\(s) sec" }
        let minutes = s / 60 + (s % 60 >= 30 ? 1 : 0)
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) hr" : "\(h) hr \(m) min"
    }

    /// VoiceOver-friendly: "12 minutes, 3 seconds".
    public static func spoken(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        return formatter.string(from: max(0, seconds.rounded())) ?? clock(seconds)
    }

    /// Fade-delay phrase for Sleep feedback: "30 min", "4 min", "40 sec".
    public static func sleepDelay(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "\(Int(seconds.rounded(.up))) sec" }
        return "\(Int((seconds / 60).rounded())) min"
    }

    /// Spelled-out fade delay for the Moon key: "30 minutes", "1 minute", "40 seconds".
    public static func sleepDelayLong(_ seconds: TimeInterval) -> String {
        if seconds < 60 {
            let n = Int(seconds.rounded(.up))
            return n == 1 ? "1 second" : "\(n) seconds"
        }
        let n = Int((seconds / 60).rounded())
        return n == 1 ? "1 minute" : "\(n) minutes"
    }
}

public enum SleepCopy {
    /// "Sleep on · fade begins in 30 min".
    public static func activated(fadeDelay: TimeInterval) -> String {
        "Sleep on · fade begins in \(TimeFormat.sleepDelay(fadeDelay))"
    }

    /// Wake extend: Play pressed soon after Sleep faded out.
    public static func backOn(fadeDelay: TimeInterval) -> String {
        "Sleep is back on · fade begins in \(TimeFormat.sleepDelay(fadeDelay))"
    }

    public static let cancelled = "Sleep off"
}
