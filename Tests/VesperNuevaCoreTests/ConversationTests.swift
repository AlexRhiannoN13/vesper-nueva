import XCTest
@testable import VesperNuevaCore

final class ConversationTests: XCTestCase {
    func testOpensListeningInTurns() {
        let s = ConversationSnapshot.opened
        XCTAssertEqual(s.mode, .turns)
        XCTAssertEqual(s.phase, .listening)
        XCTAssertEqual(s.draft, "")
        XCTAssertEqual(s.sent, 0)
    }

    func testUtteranceIsSentAndDraftClears() {
        var s = ConversationSnapshot.opened
        (s, _) = ConversationMachine.step(s, .partial("hola"))
        let (next, effects) = ConversationMachine.step(s, .utteranceEnded("hola, qué ves"))
        XCTAssertEqual(next.phase, .thinking)
        XCTAssertEqual(next.draft, "")
        XCTAssertEqual(next.sent, 1)
        XCTAssertEqual(effects, [.stopListening, .send("hola, qué ves")])
    }

    func testEmptyUtteranceKeepsListening() {
        let (s, effects) = ConversationMachine.step(.opened, .utteranceEnded("   "))
        XCTAssertEqual(s.phase, .listening)
        XCTAssertEqual(effects, [.listen])
        XCTAssertEqual(s.sent, 0)
    }

    func testModeSwitchKeepsTheDraft() {
        var s = ConversationSnapshot.opened
        (s, _) = ConversationMachine.step(s, .partial("me escuchás"))
        let (next, effects) = ConversationMachine.step(s, .setMode(.interrupt))
        XCTAssertEqual(next.mode, .interrupt)
        XCTAssertEqual(next.phase, .listening)
        XCTAssertEqual(next.draft, "me escuchás")
        XCTAssertEqual(next.sent, s.sent)
        XCTAssertTrue(effects.isEmpty)
    }

    func testTurnsIgnoreVoicesWhileSheSpeaks() {
        var s = ConversationSnapshot.opened
        s.phase = .speaking
        s.spoken = "El árbol tiene cascadas."
        s.draft = ""
        let (next, effects) = ConversationMachine.step(s, .voiceDuringReply("ruido de la calle"))
        XCTAssertEqual(next, s)
        XCTAssertTrue(effects.isEmpty)
    }

    func testInterruptStopsHerAndKeepsWhatWasHeard() {
        var s = ConversationSnapshot.opened
        s.mode = .interrupt
        s.phase = .speaking
        s.spoken = "La estación espacial tiene paneles."
        s.sent = 2
        let (next, effects) = ConversationMachine.step(s, .voiceDuringReply("no, la otra"))
        XCTAssertEqual(next.phase, .listening)
        XCTAssertEqual(next.draft, "no, la otra")
        XCTAssertEqual(next.spoken, s.spoken)
        XCTAssertEqual(next.sent, 2)
        XCTAssertEqual(effects, [.haltReply, .listen])
        let (sent, send) = ConversationMachine.step(next, .utteranceEnded("no, la otra foto"))
        XCTAssertEqual(sent.sent, 3)
        XCTAssertEqual(sent.draft, "")
        XCTAssertEqual(send, [.stopListening, .send("no, la otra foto")])
    }

    func testSwitchingToTurnsWhileSpeakingDoesNotCutHer() {
        var s = ConversationSnapshot.opened
        s.mode = .interrupt
        s.phase = .speaking
        s.spoken = "Sigo con la respuesta."
        s.draft = "parcial"
        let (next, effects) = ConversationMachine.step(s, .setMode(.turns))
        XCTAssertEqual(next.mode, .turns)
        XCTAssertEqual(next.phase, .speaking)
        XCTAssertEqual(next.spoken, "Sigo con la respuesta.")
        XCTAssertEqual(next.draft, "parcial")
        XCTAssertEqual(effects, [.stopListening])
        XCTAssertFalse(effects.contains(.haltReply))
    }

    func testReplyIsReadThenListensAgain() {
        var s = ConversationSnapshot.opened
        s.phase = .thinking
        s.sent = 1
        let (speaking, read) = ConversationMachine.step(s, .replyReady("Me quedo con la foto 2."))
        XCTAssertEqual(speaking.phase, .speaking)
        XCTAssertEqual(speaking.spoken, "Me quedo con la foto 2.")
        XCTAssertEqual(speaking.sent, 1)
        XCTAssertEqual(read, [.stopListening, .read("Me quedo con la foto 2.")])
        let (back, listen) = ConversationMachine.step(speaking, .readFinished)
        XCTAssertEqual(back.phase, .listening)
        XCTAssertEqual(back.spoken, "Me quedo con la foto 2.")
        XCTAssertEqual(listen, [.listen])
    }

    func testInterruptModeListensWhileReading() {
        var s = ConversationSnapshot.opened
        s.mode = .interrupt
        s.phase = .thinking
        let (_, effects) = ConversationMachine.step(s, .replyReady("Te leo esto."))
        XCTAssertEqual(effects, [.listen, .read("Te leo esto.")])
    }

    func testSilenceAfterTheLastWordsSendsTheTurn() {
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(TurnEnd.due(since: start, now: start.addingTimeInterval(0.6), draft: "Hola, todo bien", listening: true))
        XCTAssertTrue(TurnEnd.due(since: start, now: start.addingTimeInterval(1.5), draft: "Hola, todo bien", listening: true))
        XCTAssertFalse(TurnEnd.due(since: start, now: start.addingTimeInterval(2), draft: "   ", listening: true))
        XCTAssertFalse(TurnEnd.due(since: start, now: start.addingTimeInterval(2), draft: "Hola", listening: false))
    }

    func testEchoOfHerOwnVoiceIsNotAnInterrupt() {
        let hers = "Hola, Alex. ¿En qué te puedo ayudar?"
        XCTAssertFalse(EchoGuard.shouldInterrupt(heard: "cascadas", spoken: "El árbol tiene cascadas de agua."))
        XCTAssertFalse(EchoGuard.shouldInterrupt(heard: "a", spoken: "El árbol."))
        XCTAssertFalse(EchoGuard.shouldInterrupt(heard: "hola alex en que te puedo ayudar", spoken: hers))
        XCTAssertFalse(EchoGuard.shouldInterrupt(heard: "hola alex en que te puedo ayudar hoy", spoken: hers))
        XCTAssertTrue(EchoGuard.shouldInterrupt(heard: "pará", spoken: "El árbol tiene cascadas."))
        XCTAssertTrue(EchoGuard.shouldInterrupt(heard: "no", spoken: hers))
        XCTAssertTrue(EchoGuard.shouldInterrupt(heard: "no, la foto 1", spoken: "Me gusta más la foto 2."))
        XCTAssertTrue(EchoGuard.shouldInterrupt(heard: "contame otra cosa", spoken: hers))
        XCTAssertTrue(EchoGuard.shouldInterrupt(heard: hers + " contame otra", spoken: hers))
    }

    func testYourWordsStayAndHersDrop() {
        let hers = "Hola, Alex. ¿En qué te puedo ayudar?"
        XCTAssertEqual(
            EchoGuard.onlyYours(heard: "Hola Alex en qué te puedo ayudar no la otra", spoken: hers),
            "no la otra"
        )
        XCTAssertEqual(
            EchoGuard.onlyYours(heard: "no, la foto 1", spoken: "Me gusta más la foto 2."),
            "no la foto 1"
        )
        XCTAssertEqual(EchoGuard.onlyYours(heard: "contame otra cosa", spoken: hers), "contame otra cosa")
    }

    func testGoodbyeClosesOnlyWhenBothSaidIt() {
        XCTAssertTrue(Farewell.userSaidGoodbye("chau"))
        XCTAssertTrue(Farewell.userSaidGoodbye("chao chao"))
        XCTAssertFalse(Farewell.userSaidGoodbye("le dije chau a mi vieja"))
        XCTAssertFalse(Farewell.shouldClose(user: "le dije chau a mi vieja", reply: "Chau \(Farewell.mark)"))
        XCTAssertTrue(Farewell.shouldClose(user: "chau", reply: "Chau, nos vemos."))
        XCTAssertTrue(Farewell.shouldClose(user: "chau", reply: "Listo \(Farewell.mark)", marked: true))
        XCTAssertFalse(Farewell.shouldClose(user: "chau", reply: "Te cuento lo de la foto."))
        XCTAssertEqual(Farewell.visible("Chau. \(Farewell.mark)"), "Chau.")
        XCTAssertFalse(Farewell.closes(voiceHeard: true))
        XCTAssertTrue(Farewell.closes(voiceHeard: false))
        XCTAssertEqual(Farewell.pause, 3)
    }

    func testReadingStartsBeforeTheReplyEnds() {
        var s = ConversationSnapshot.opened
        (s, _) = ConversationMachine.step(s, .utteranceEnded("hola"))
        let (started, effects) = ConversationMachine.step(s, .replyStarted("Hola, qué tal."))
        XCTAssertEqual(started.phase, .speaking)
        XCTAssertEqual(effects, [.stopListening])
        let (grown, none) = ConversationMachine.step(started, .replyGrew("Hola, qué tal. Contame."))
        XCTAssertEqual(grown.spoken, "Hola, qué tal. Contame.")
        XCTAssertTrue(none.isEmpty)
        // Si en el medio la cortaron, lo que sigue llegando no vuelve a hablar.
        var barge = started
        barge.mode = .interrupt
        let (cut, _) = ConversationMachine.step(barge, .voiceDuringReply("pará un poco"))
        XCTAssertEqual(ConversationMachine.step(cut, .replyGrew("más texto")).0, cut)
    }
}
