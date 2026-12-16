import Testing
@testable import FreefallCore

@Suite struct WakePhraseTests {
    @Test func noWakePhraseIsNil() {
        #expect(WakePhrase.command(in: "open Safari please") == nil)
        #expect(WakePhrase.command(in: "") == nil)
        #expect(WakePhrase.command(in: "okay then") == nil)
        #expect(WakePhrase.command(in: "the macro is ok") == nil)
    }

    @Test func phraseAloneIsEmpty() {
        #expect(WakePhrase.command(in: "OK Mac") == "")
        #expect(WakePhrase.command(in: "Okay, Mac.") == "")
        #expect(WakePhrase.command(in: "Ô kê Mác") == "")
    }

    @Test func commandAfterPhrase() {
        #expect(WakePhrase.command(in: "OK Mac open Safari") == "open Safari")
        #expect(WakePhrase.command(in: "hmm okay Mac, scroll down.") == "scroll down")
        #expect(WakePhrase.command(in: "Ô kê Mác mở Safari") == "mở Safari")
        #expect(WakePhrase.command(in: "ok max mở thư mục Downloads") == "mở thư mục Downloads")
        #expect(WakePhrase.command(in: "OK Mac next tab") == "next tab")
    }

    @Test func whatTheVietnameseRecognizerWrites() {
        #expect(WakePhrase.command(in: "Ok Mark mở Teams") == "mở Teams")
        #expect(WakePhrase.command(in: "OK Mar") == "")
        #expect(WakePhrase.command(in: "OK Mark") == "")
        #expect(WakePhrase.command(in: "Ok bác mở mail") == "mở mail")
    }

    @Test func lastPhraseWins() {
        #expect(WakePhrase.command(in: "OK Mac open Notes OK Mac open Safari") == "open Safari")
    }

    @Test func spokenControls() {
        #expect(WakePhrase.control(in: "Hide Hide") == .hide)
        #expect(WakePhrase.control(in: "hide, hide.") == .hide)
        #expect(WakePhrase.control(in: "Quit quit") == .quit)
        #expect(WakePhrase.control(in: "OK Mac quit quit") == .quit)
        #expect(WakePhrase.control(in: "hide the window") == nil)
        #expect(WakePhrase.control(in: "quit Safari") == nil)
        #expect(WakePhrase.control(in: "quite quiet") == nil)
    }
}
