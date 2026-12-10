import AudioExceptionFixtures
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Audio engine exception boundary")
struct AudioEngineExceptionTests {
    @Test func catchesCppExceptionsAtTheAudioBoundary() {
        #expect(AudioFixtureCatchesCppException())
    }

    @Test func catchesObjectiveCExceptionsFromTypedPlayerOperations() {
        #expect(AudioFixtureCatchesObjectiveCException())
    }

    @Test func preservesNSErrorReturnedByEngineStart() {
        do {
            try AudioEngineSafety.start(AudioFixtureFailingStartEngine())
            Issue.record("Expected the engine's start error")
        } catch {
            let error = error as NSError
            #expect(error.domain == "test.audio.start")
            #expect(error.code == 73)
        }
    }

    @Test func preservesObjectiveCAndCppExceptionDetailsAndGuardsNullPointers() {
        do {
            try AudioEngineSafety.start(AudioFixtureObjectiveCExceptionStartEngine())
            Issue.record("Expected Objective-C exception error")
        } catch {
            let error = error as NSError
            #expect(error.domain == "com.zfdang.remote-buddy.audio-exception")
            #expect(error.code == 1)
            #expect(error.localizedDescription.contains("Simulated start ObjC exception"))
        }

        do {
            try AudioEngineSafety.start(AudioFixtureCppExceptionStartEngine())
            Issue.record("Expected C++ exception error")
        } catch {
            let error = error as NSError
            #expect(error.domain == "com.zfdang.remote-buddy.audio-exception")
            #expect(error.code == 2)
            #expect(error.localizedDescription.contains("Simulated start C++ exception"))
        }

        #expect(AudioFixtureHandlesNullOutputPointers())
    }
}
