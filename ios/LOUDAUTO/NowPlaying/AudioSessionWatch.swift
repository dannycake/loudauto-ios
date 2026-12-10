// What the audio session's news means for the player: a phone call or another app taking the
// audio (an interruption) pauses it, and resumes it after if the system says to and it was
// playing; unplugged headphones pause it. Only while it plays on this phone, and only requests to
// the engine: never Soloist's audio.
import AVFoundation

enum AudioSessionWatch {
    /// The audio session's news that matters to the player.
    enum Event: Equatable, Sendable {
        case interruptionBegan
        case interruptionEnded(shouldResume: Bool)
        /// The route's old output went away (headphones unplugged, a Bluetooth device gone).
        case oldDeviceGone
    }

    enum Action: Equatable, Sendable {
        case pause
        /// Activate the audio session again, then play.
        case resume
    }

    /// The event in a notification's `name` and `userInfo`; nil for one that doesn't matter.
    nonisolated static func event(_ name: Notification.Name, _ info: [AnyHashable: Any]?) -> Event? {
        guard let info else { return nil }
        switch name {
        case AVAudioSession.interruptionNotification:
            guard let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
            switch type {
            case .began:
                // Sent late, as the app comes back, for a suspension: nothing was interrupted.
                if let reason = (info[AVAudioSessionInterruptionReasonKey] as? UInt)
                    .flatMap(AVAudioSession.InterruptionReason.init(rawValue:)), reason == .appWasSuspended {
                    return nil
                }
                return .interruptionBegan
            case .ended:
                let options = AVAudioSession.InterruptionOptions(
                    rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                return .interruptionEnded(shouldResume: options.contains(.shouldResume))
            @unknown default:
                return nil
            }
        case AVAudioSession.routeChangeNotification:
            guard let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return nil }
            return .oldDeviceGone
        default:
            return nil
        }
    }

    /// Whether the last interruption paused a playing player, so its end only resumes that.
    /// Only playback on this phone is touched: its audio session hears calls and unplugged
    /// headphones while the app is only controlling another device, which they must not pause.
    struct Policy: Sendable {
        private(set) var pausedForInterruption = false

        /// What to do about `event`; `playing`: whether the player plays as it comes; `here`:
        /// whether it plays on this phone.
        mutating func action(_ event: Event, playing: Bool, here: Bool) -> Action? {
            switch event {
            case .interruptionBegan:
                pausedForInterruption = playing && here
                return here ? .pause : nil
            case .interruptionEnded(let shouldResume):
                defer { pausedForInterruption = false }
                return shouldResume && pausedForInterruption && here ? .resume : nil
            case .oldDeviceGone:
                pausedForInterruption = false
                return here ? .pause : nil
            }
        }
    }
}
