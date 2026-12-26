import Testing
@testable import RemoteMic

@Suite("Voice Fn hold")
struct VoiceFunctionKeyLatchTests {
    @Test func pendingDownRejectsEveryReentrantStartBeforeThePhysicalPressExists() {
        var latch = VoiceFunctionKeyLatch()

        #expect(latch.transition(streaming: true) == .press)
        #expect(VoiceKeyPendingDownPolicy.shouldRejectStart(streaming: true, pendingDown: true))
        #expect(!VoiceKeyPendingDownPolicy.shouldRejectStart(streaming: true, pendingDown: false))

        latch.rollback(.press)
        #expect(!latch.isHeld)
    }

    @Test func emitsOnePressAndOneReleasePerStream() {
        var latch = VoiceFunctionKeyLatch()

        #expect(latch.transition(streaming: false) == nil)
        #expect(latch.transition(streaming: true) == .press)
        #expect(latch.transition(streaming: true) == nil)
        #expect(latch.isHeld)
        #expect(latch.transition(streaming: false) == .release)
        #expect(latch.transition(streaming: false) == nil)
        #expect(!latch.isHeld)
    }

    @Test func aFailedReleaseStaysHeldAndCanBeRetried() {
        var latch = VoiceFunctionKeyLatch()

        #expect(latch.transition(streaming: true) == .press)
        #expect(latch.transition(streaming: false) == .release)
        latch.rollback(.release)
        #expect(latch.isHeld)
        #expect(latch.transition(streaming: false) == .release)
    }

    @Test func resetAllowsANewPressAfterAForcedRelease() {
        var latch = VoiceFunctionKeyLatch()

        #expect(latch.transition(streaming: true) == .press)
        latch.reset()
        #expect(!latch.isHeld)
        #expect(latch.transition(streaming: false) == nil)
        #expect(latch.transition(streaming: true) == .press)
    }
}
