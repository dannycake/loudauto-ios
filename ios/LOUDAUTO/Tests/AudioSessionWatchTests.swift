import AVFoundation
import Testing

@testable import LOUDAUTO

private func interruption(_ type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions = [],
                          reason: AVAudioSession.InterruptionReason? = nil) -> AudioSessionWatch.Event? {
    var info: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: type.rawValue]
    if type == .ended { info[AVAudioSessionInterruptionOptionKey] = options.rawValue }
    if let reason { info[AVAudioSessionInterruptionReasonKey] = reason.rawValue }
    return AudioSessionWatch.event(AVAudioSession.interruptionNotification, info)
}

private func routeChange(_ reason: AVAudioSession.RouteChangeReason) -> AudioSessionWatch.Event? {
    AudioSessionWatch.event(AVAudioSession.routeChangeNotification,
                            [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
}

/// The notifications that matter, read from their user info.
@Test func audioSessionEvents() {
    #expect(interruption(.began) == .interruptionBegan)
    #expect(interruption(.ended, options: .shouldResume) == .interruptionEnded(shouldResume: true))
    #expect(interruption(.ended) == .interruptionEnded(shouldResume: false))
    #expect(routeChange(.oldDeviceUnavailable) == .oldDeviceGone)
}

/// And the ones that don't: a new device, a category change, an interruption that only says
/// the app was suspended (iOS sends it late, on the way back), another notification, no info.
@Test func audioSessionNewsThatDoesntMatter() {
    #expect(routeChange(.newDeviceAvailable) == nil)
    #expect(routeChange(.categoryChange) == nil)
    #expect(interruption(.began, reason: .appWasSuspended) == nil)
    #expect(AudioSessionWatch.event(AVAudioSession.mediaServicesWereResetNotification, [:]) == nil)
    #expect(AudioSessionWatch.event(AVAudioSession.interruptionNotification, nil) == nil)
}

/// A call while playing pauses; its end resumes when the system says to.
@Test func interruptionPausesAndResumes() {
    var policy = AudioSessionWatch.Policy()
    let began = policy.action(.interruptionBegan, playing: true, here: true)
    #expect(began == .pause)
    let ended = policy.action(.interruptionEnded(shouldResume: true), playing: false, here: true)
    #expect(ended == .resume)
    let again = policy.action(.interruptionEnded(shouldResume: true), playing: false, here: true)
    #expect(again == nil, "one resume per interruption")
}

/// An interruption over a paused player pauses (harmless) but never starts it after; one the
/// system says not to resume from doesn't.
@Test func interruptionOnlyResumesWhatItPaused() {
    var paused = AudioSessionWatch.Policy()
    let began = paused.action(.interruptionBegan, playing: false, here: true)
    #expect(began == .pause)
    let ended = paused.action(.interruptionEnded(shouldResume: true), playing: false, here: true)
    #expect(ended == nil)

    var playing = AudioSessionWatch.Policy()
    _ = playing.action(.interruptionBegan, playing: true, here: true)
    let notToResume = playing.action(.interruptionEnded(shouldResume: false), playing: false, here: true)
    #expect(notToResume == nil)
}

/// Unplugged headphones pause, and an interruption's end after that doesn't resume.
@Test func unpluggedHeadphonesPause() {
    var policy = AudioSessionWatch.Policy()
    _ = policy.action(.interruptionBegan, playing: true, here: true)
    let gone = policy.action(.oldDeviceGone, playing: false, here: true)
    #expect(gone == .pause)
    let ended = policy.action(.interruptionEnded(shouldResume: true), playing: false, here: true)
    #expect(ended == nil)
}

/// Playing on another device: a call, its end and unplugged headphones leave it alone (the
/// phone's session hears them all the same).
@Test func onlyWhatPlaysHereIsPaused() {
    var policy = AudioSessionWatch.Policy()
    let began = policy.action(.interruptionBegan, playing: true, here: false)
    #expect(began == nil)
    let ended = policy.action(.interruptionEnded(shouldResume: true), playing: false, here: false)
    #expect(ended == nil)
    let gone = policy.action(.oldDeviceGone, playing: true, here: false)
    #expect(gone == nil)

    // Paused here, then moved elsewhere before the call ended: not started over there.
    var moved = AudioSessionWatch.Policy()
    _ = moved.action(.interruptionBegan, playing: true, here: true)
    let movedEnd = moved.action(.interruptionEnded(shouldResume: true), playing: false, here: false)
    #expect(movedEnd == nil)
}
