import Foundation
import Testing
@testable import RemoteMic

struct MicrophoneVoiceLifecycleTests {
    @Test func stopsOnlyAfterTheQueuedAudioHasDrained() throws {
        var state = MicrophoneVoiceLifecycle()
        state.start()
        let generationValue = state.beginStop()
        let generation = try #require(generationValue)
        #expect(state.isActive && state.isStopping)
        #expect(state.completeStop(generation: generation) == true)
        #expect(!state.isActive && !state.isStopping)
    }

    @Test func aSecondStopRequestIsIgnored() throws {
        var state = MicrophoneVoiceLifecycle()
        #expect(state.beginStop() == nil)
        state.start()
        let generationValue = state.beginStop()
        let generation = try #require(generationValue)
        #expect(state.beginStop() == nil)
        #expect(state.completeStop(generation: generation) == true)
        #expect(state.completeStop(generation: generation) == false)
    }

    @Test func aStaleDrainCannotStopANewerSession() throws {
        var state = MicrophoneVoiceLifecycle()
        state.start()
        let staleValue = state.beginStop()
        let stale = try #require(staleValue)
        state.reset()
        state.start()
        #expect(state.completeStop(generation: stale) == false)
        #expect(state.isActive)
        let currentValue = state.beginStop()
        let current = try #require(currentValue)
        #expect(state.completeStop(generation: stale) == false)
        #expect(state.completeStop(generation: current) == true)
    }

    @Test func drainingKeepsTheVirtualMicrophoneOpenDuringSleep() throws {
        var lifecycle = MicrophoneVoiceLifecycle()
        var suspension = SystemAudioSuspensionState()
        lifecycle.start()
        let generationValue = lifecycle.beginStop()
        let generation = try #require(generationValue)
        let suspensionChanged = suspension.apply(.systemWillSleep)
        #expect(suspensionChanged)
        func outputIsNeeded() -> Bool {
            VirtualAudioConnectionLifecyclePolicy.shouldBeActive(
                readyBluetoothBridgeCount: 0,
                bluetoothVoiceActive: false,
                microphoneVoiceActive: lifecycle.isActive,
                systemSuspended: suspension.isSuspended
            )
        }
        #expect(outputIsNeeded())
        #expect(lifecycle.completeStop(generation: generation) == true)
        #expect(!outputIsNeeded())
    }

    /// The Mac's own microphone only supplies the sound; the user presses their voice key themselves.
    /// These methods are private and need a real microphone, so the test follows every call they
    /// make inside `BridgeAppModel` instead of running them.
    @Test func macMicrophoneNeverSendsVoiceKeyOrFnTapEvents() throws {
        let methods = try Self.modelMethods()
        let microphoneMethods = [
            "toggleMacMicrophone", "prepareMacMicrophone", "startMacMicrophoneCapture",
            "startMicrophoneVoice", "receiveMicrophoneAudio", "stopMicrophoneVoice",
            "finishMicrophoneVoiceStop", "releaseVirtualAudioOutputIfUnused",
            "refreshBackupMicrophone", "receiveBackupMicrophoneAudio", "stopBackupMicrophoneCapture",
        ]
        for name in microphoneMethods {
            #expect(methods[name] != nil, "BridgeAppModel has no \(name)")
        }
        #expect(Self.keySenders(reachableFrom: microphoneMethods, in: methods) == [])

        // The same search must find the keys that a remote's voice button does send.
        let remoteSenders = Self.keySenders(reachableFrom: ["startBluetoothVoice"], in: methods)
        #expect(remoteSenders.contains("startBluetoothVoice: voiceFnTapSession."))
        #expect(remoteSenders.contains("updateVoiceKeyState: setVoiceKeyPressed("))
    }

    /// Everything that puts a key event, a voice key or an Fn tap into the system.
    private static let keySendingCode = [
        "voiceFnTapSession.", "setVoiceKeyPressed(", "sendVoiceTrigger(", "setVoiceTriggerPressed(",
        "setFunctionKeyPressed(", "KeyboardInjector.send", "ShortcutEventSequence.send",
        "KeyboardHoldExecution", "CGEvent(",
    ]

    /// The bodies of the methods of `BridgeAppModel`; overloads share one entry.
    private static func modelMethods() throws -> [String: String] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let start = try #require(source.range(of: "final class BridgeAppModel"))
        let declaration = try NSRegularExpression(
            pattern: #"^    (?:@\w+ )?(?:(?:private|static) )*func (\w+)"#
        )
        var methods: [String: String] = [:]
        var current: String?
        for line in source[start.lowerBound...].components(separatedBy: "\n") {
            if current == nil {
                let match = declaration.firstMatch(
                    in: line, range: NSRange(line.startIndex..., in: line)
                )
                guard let match, let name = Range(match.range(at: 1), in: line) else { continue }
                // The declaration itself is left out, so a method does not count as calling itself.
                methods[String(line[name]), default: ""] += line[name.upperBound...] + "\n"
                current = line.hasSuffix("}") ? nil : String(line[name])
            } else if let name = current {
                methods[name, default: ""] += line + "\n"
                if line == "    }" { current = nil }
            }
        }
        return methods
    }

    /// Follows the calls to other methods of the model and lists what sends a key, as "method: code".
    private static func keySenders(
        reachableFrom roots: [String],
        in methods: [String: String]
    ) -> [String] {
        guard let call = try? NSRegularExpression(
            pattern: #"(?<![\w.])(?:self\??\.|Self\.)?(\w+)\s*[({]"#
        ) else { return ["invalid pattern"] }
        var pending = roots
        var visited = Set<String>()
        var senders: [String] = []
        while let name = pending.popLast() {
            guard let body = methods[name], visited.insert(name).inserted else { continue }
            senders += keySendingCode.filter(body.contains).map { "\(name): \($0)" }
            for match in call.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
                if let called = Range(match.range(at: 1), in: body) { pending.append(String(body[called])) }
            }
        }
        return senders.sorted()
    }
}
