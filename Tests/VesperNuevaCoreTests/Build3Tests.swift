import XCTest
@testable import VesperNuevaCore

/// Build 3: pensamiento real de Gemma 4, Retomar y fecha/hora. Todo con datos ficticios.
final class ThinkingTemplateTests: XCTestCase {
    private let msgs = [PromptMessage(role: .system, content: "SISTEMA"), PromptMessage(role: .user, content: "hola")]

    /// Lo que genera la plantilla oficial (chat_template.jinja de Google) para estos mensajes.
    func testMatchesOfficialTemplateThinkingOff() {
        XCTAssertEqual(Gemma4Template.render(msgs, edge: false, thinking: false),
                       "<|turn>system\nSISTEMA<turn|>\n<|turn>user\nhola<turn|>\n<|turn>model\n<|channel>thought\n<channel|>")
        XCTAssertEqual(Gemma4Template.render(msgs, edge: true, thinking: false),
                       "<|turn>system\nSISTEMA<turn|>\n<|turn>user\nhola<turn|>\n<|turn>model\n")
    }

    func testMatchesOfficialTemplateThinkingOn() {
        // enable_thinking: «<|think|>\n» al principio del primer turno de sistema, y SIN bloque vacío (E4B y 12B).
        let on12 = Gemma4Template.render(msgs, edge: false, thinking: true)
        XCTAssertEqual(on12, "<|turn>system\n<|think|>\nSISTEMA<turn|>\n<|turn>user\nhola<turn|>\n<|turn>model\n")
        XCTAssertEqual(Gemma4Template.render(msgs, edge: true, thinking: true), on12)
        XCTAssertFalse(on12.contains("<|channel>"))
    }

    func testNoPromptInstructionIsUsedForThinking() {
        // El mecanismo es el token de la plantilla, no un texto pidiendo «pensá paso a paso».
        let off = Gemma4Template.render(msgs, edge: false, thinking: false)
        let on = Gemma4Template.render(msgs, edge: false, thinking: true)
        XCTAssertEqual(on.replacingOccurrences(of: "<|think|>\n", with: ""), off.replacingOccurrences(of: "<|channel>thought\n<channel|>", with: ""))
    }

    func testHistoryNeverCarriesThoughts() {
        let history = [PromptMessage(role: .system, content: "S"), PromptMessage(role: .user, content: "a"),
                       PromptMessage(role: .assistant, content: "<|channel>thought\nPENSAMIENTO SECRETO<channel|>Respuesta vieja"),
                       PromptMessage(role: .user, content: "b")]
        let out = Gemma4Template.render(history, edge: false, thinking: true)
        XCTAssertFalse(out.contains("PENSAMIENTO SECRETO"))
        XCTAssertTrue(out.contains("<|turn>model\nRespuesta vieja<turn|>"))
        XCTAssertEqual(Gemma4Template.stripThinking("<|channel>thought\nx<channel|>A<|channel>thought\ny<channel|>B"), "AB")
    }

    func testStoredThreadHistoryIsClean() {
        var t = ChatThread()
        t.messages = [ChatMessage(role: .user, text: "hola"),
                      ChatMessage(role: .assistant, text: "<|channel>thought\nno debe pasar<channel|>Hola, ¿qué tal?"),
                      ChatMessage(role: .user, text: "seguí")]
        XCTAssertEqual(t.promptHistory.map(\.content), ["hola", "Hola, ¿qué tal?", "seguí"])
    }

    func testThinkingSupportFromTemplateAndVocab() {
        let official = "{%- if enable_thinking -%}{{- '<|think|>\\n' -}}{%- endif -%}"
        let all: (String) -> Bool = { _ in true }
        XCTAssertEqual(ThinkingSupport.evaluate(family: .gemma4(edge: true), chatTemplate: official, isSingleToken: all), .supported)
        XCTAssertEqual(ThinkingSupport.evaluate(family: .gemma4(edge: false), chatTemplate: official, isSingleToken: all), .supported)
        XCTAssertFalse(ThinkingSupport.evaluate(family: .native, chatTemplate: official, isSingleToken: all).isSupported)
        XCTAssertFalse(ThinkingSupport.evaluate(family: .gemma4(edge: false), chatTemplate: "{{ messages }}", isSingleToken: all).isSupported)
        XCTAssertFalse(ThinkingSupport.evaluate(family: .gemma4(edge: false), chatTemplate: nil, isSingleToken: all).isSupported)
        XCTAssertFalse(ThinkingSupport.evaluate(family: .gemma4(edge: false), chatTemplate: official, isSingleToken: { $0 != "<|think|>" }).isSupported)
    }

    func testBudgetKeepsAnswerWhole() {
        let off = GenerationBudget.plan(contextSize: 8192, maxAnswer: 1024, thinking: false)
        XCTAssertEqual(off.thinking, 0)
        XCTAssertEqual(off.total, 1024)
        let on = GenerationBudget.plan(contextSize: 8192, maxAnswer: 1024, thinking: true)
        XCTAssertEqual(on.answer, 1024, "la respuesta conserva su máximo")
        XCTAssertEqual(on.thinking, 2048)
        XCTAssertEqual(on.promptBudget, 8192 - 3072 - 32)
        XCTAssertEqual(GenerationBudget.plan(contextSize: 4096, maxAnswer: 1024, thinking: true).thinking, 1024)
        XCTAssertEqual(GenerationBudget.plan(contextSize: 2048, maxAnswer: 512, thinking: true).thinking, 512)
        XCTAssertGreaterThanOrEqual(GenerationBudget.plan(contextSize: 2048, maxAnswer: 1024, thinking: true).promptBudget, 256)
    }

    func testThinkingSettingPersistsAndOldSettingsStillLoad() {
        let name = "vn.test.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        XCTAssertFalse(EngineSettings.load(d).thinking)
        var s = EngineSettings(); s.thinking = true; s.contextSize = 8192
        s.save(d)
        XCTAssertTrue(EngineSettings.load(d).thinking)
        XCTAssertEqual(EngineSettings.load(d).contextSize, 8192)
        // Ajustes de la build 1/2 (sin «thinking»): se leen, no se pierden.
        d.set(Data(#"{"contextSize":8192,"maxOutputTokens":768,"temperature":0.7,"gpu":true,"customNote":""}"#.utf8), forKey: EngineSettings.key)
        let old = EngineSettings.load(d)
        XCTAssertEqual(old.contextSize, 8192)
        XCTAssertEqual(old.maxOutputTokens, 768)
        XCTAssertFalse(old.thinking)
        XCTAssertTrue(EngineSettings.contextChoices.contains(8192))
    }
}

final class ThinkingMeterTests: XCTestCase {
    /// Pedazos como los entrega el motor (los tokens especiales llegan enteros).
    private let thinkingRun = ["<|channel>", "thought", "\n", "Primero", " veo", " A", ".", "<channel|>", "La", " respuesta", " es", " B", ".", "<turn|>"]

    func testCountsThoughtVsAnswerTokens() {
        var m = ThinkingMeter()
        for (i, p) in thinkingRun.enumerated() { m.add(piece: p, elapsedMs: (i + 1) * 100) }
        XCTAssertEqual(m.tokens, 14)
        XCTAssertEqual(m.thinkingTokens, 8, "apertura + nombre + salto + 4 de texto + cierre")
        XCTAssertEqual(m.answerTokens, 6)
        XCTAssertEqual(m.firstVisibleMs, 900, "«La» es el 9.º token")
        XCTAssertFalse(m.inThought)
    }

    func testNoThinkingMeansZeroThoughtTokens() {
        var m = ThinkingMeter()
        for (i, p) in ["Hola", ",", " che", ".", "<turn|>"].enumerated() { m.add(piece: p, elapsedMs: i * 10 + 50) }
        XCTAssertEqual(m.thinkingTokens, 0)
        XCTAssertEqual(m.firstVisibleMs, 50)
    }

    func testStillThinkingHasNoVisibleYet() {
        var m = ThinkingMeter()
        for p in ["<|channel>", "thought", "\n", "pienso", " mucho"] { m.add(piece: p, elapsedMs: 10) }
        XCTAssertTrue(m.inThought)
        XCTAssertNil(m.firstVisibleMs)
        XCTAssertEqual(m.thinkingTokens, 5)
        m.forceClose()
        XCTAssertFalse(m.inThought)
        m.add(piece: "Listo", elapsedMs: 20)
        XCTAssertEqual(m.firstVisibleMs, 20)
        XCTAssertEqual(m.answerTokens, 1)
    }

    /// Paridad con pensamiento encendido: lo mostrado al final = lo limpio de la concatenación de los pedazos,
    /// y el pensamiento no aparece nunca (ni en vivo ni al final).
    func testParityWithThinkingOn() {
        var raw = "", shown = ""
        for p in thinkingRun {
            raw += p
            let v = ReplySanitizer.parse(raw, streaming: true).visible
            XCTAssertFalse(v.contains("Primero"), v)
            if !v.isEmpty { shown = v }
        }
        let final = ReplySanitizer.finalVisible(raw: raw, lastStreamed: shown)
        XCTAssertEqual(final, ReplySanitizer.parse(thinkingRun.joined(), streaming: false).visible)
        XCTAssertEqual(final, "La respuesta es B.")
        XCTAssertEqual(SpeechText.prepare(final), "La respuesta es B.")
    }

    func testStatsLineFromRealCounts() {
        let s = ReplyStats(promptTokens: 700, generatedTokens: 452, tokensPerSecond: 10.1, finish: "stop",
                           thinking: true, thinkingTokens: 312, firstVisibleMs: 31_000, totalMs: 45_200)
        XCTAssertEqual(s.answerTokens, 140)
        XCTAssertEqual(s.line, "700+452 tok · 10.1 tok/s · pensó 312 tok · respuesta 140 tok · 1.ª palabra 31,0 s de 45,2 s")
        let old = ReplyStats(promptTokens: 704, generatedTokens: 26, tokensPerSecond: 17.2, finish: "stop")
        XCTAssertEqual(old.line, "704+26 tok · 17.2 tok/s", "las respuestas viejas se ven igual que antes")
        var capped = s; capped.thinkingCapped = true; capped.finish = "background"
        XCTAssertTrue(capped.line.contains("pensamiento cortado en su tope"))
        XCTAssertTrue(capped.line.hasSuffix("· interrumpida"))
    }
}

final class ResumeTests: XCTestCase {
    private let sys = PromptMessage(role: .system, content: "S")
    private let user = PromptMessage(role: .user, content: "Contame una historia")

    func testPrefillPromptHasNoNewTurn12B() {
        let p = Gemma4Template.render([sys, user], edge: false, thinking: false, prefill: "Había una vez")
        XCTAssertTrue(p.hasSuffix("<|turn>model\n<|channel>thought\n<channel|>Había una vez"))
        XCTAssertFalse(p.hasSuffix("<turn|>\n"), "el turno del modelo queda abierto")
        XCTAssertEqual(p.components(separatedBy: "<|turn>model").count - 1, 1)
    }

    func testPrefillWithThinkingSkipsRethinking() {
        let p = Gemma4Template.render([sys, user], edge: false, thinking: true, prefill: "Había una vez")
        XCTAssertTrue(p.hasPrefix("<|turn>system\n<|think|>\n"))
        XCTAssertTrue(p.hasSuffix("<|turn>model\n<|channel>thought\n<channel|>Había una vez"))
        let e4 = Gemma4Template.render([sys, user], edge: true, thinking: false, prefill: "Había una vez")
        XCTAssertTrue(e4.hasSuffix("<|turn>model\nHabía una vez"))
    }

    func testPrefillIsNeutralized() {
        let p = Gemma4Template.render([sys, user], edge: true, prefill: "texto con <|turn> adentro")
        XCTAssertFalse(p.hasSuffix("<|turn> adentro"))
    }

    func testPlanAndCanResume() {
        var t = ChatThread()
        let u = ChatMessage(role: .user, text: "hola")
        var a = ChatMessage(role: .assistant, text: "Había una vez un")
        a.interruption = Interruption(reason: "segundo_plano", duringThought: false)
        t.messages = [u, a]
        XCTAssertTrue(ResumePlan.canResume(a, in: t))
        XCTAssertEqual(ResumePlan.plan(for: a), .continueAnswer(prefix: "Había una vez un"))
        // El historial para retomar NO incluye la respuesta cortada (va como prefijo).
        XCTAssertEqual(t.promptHistory(before: a.id).map(\.content), ["hola"])
        var empty = a; empty.text = ""; empty.interruption = Interruption(reason: "app_cerrada", duringThought: true)
        XCTAssertEqual(ResumePlan.plan(for: empty), .restart)
        // Si después hubo otro mensaje, ya no se puede retomar.
        t.messages.append(ChatMessage(role: .user, text: "otra cosa"))
        XCTAssertFalse(ResumePlan.canResume(a, in: t))
        var done = a; done.interruption = nil
        XCTAssertFalse(ResumePlan.canResume(done, in: ChatThread(messages: [u, done])))
    }

    func testMergeAppendsOnlyNewText() {
        XCTAssertEqual(ResumeMerge.combine(confirmed: "Había una vez un", continuationRaw: " gato que vivía en Junio.<turn|>", streaming: false),
                       "Había una vez un gato que vivía en Junio.")
        XCTAssertEqual(ResumeMerge.combine(confirmed: "Había una vez un ga", continuationRaw: "to negro.", streaming: false),
                       "Había una vez un gato negro.")
        XCTAssertEqual(ResumeMerge.combine(confirmed: "Primer párrafo.", continuationRaw: "\n\nSegundo párrafo.", streaming: false),
                       "Primer párrafo.\n\nSegundo párrafo.")
    }

    func testMergeDropsRepeatedTail() {
        let confirmed = "El primer paso es ordenar los datos de menor a mayor"
        XCTAssertEqual(ResumeMerge.combine(confirmed: confirmed, continuationRaw: " ordenar los datos de menor a mayor y después buscar la mediana.", streaming: false),
                       confirmed + " y después buscar la mediana.")
    }

    func testMergeDropsFullRestart() {
        let confirmed = "La respuesta es B porque"
        XCTAssertEqual(ResumeMerge.combine(confirmed: confirmed, continuationRaw: "La respuesta es B porque A miente.", streaming: false),
                       "La respuesta es B porque A miente.")
    }

    func testMergeNeverLosesConfirmedText() {
        let confirmed = "Texto ya confirmado."
        for cont in ["", "<turn|>", "   ", "<|channel>thought\nsolo piensa", " Y sigue."] {
            XCTAssertTrue(ResumeMerge.combine(confirmed: confirmed, continuationRaw: cont, streaming: false).hasPrefix(confirmed), cont)
        }
    }

    func testMergeStreamingIsMonotonicAndMatchesFinal() {
        let confirmed = "Uno, dos, tres, cuatro"
        let pieces = [",", " cinco", ",", " seis", ".", "<turn|>"]
        var raw = "", last = confirmed
        for p in pieces {
            raw += p
            let v = ResumeMerge.combine(confirmed: confirmed, continuationRaw: raw, streaming: true)
            XCTAssertTrue(v.hasPrefix(confirmed))
            XCTAssertTrue(v.hasPrefix(last) || last == confirmed, "\(last) → \(v)")
            last = v
        }
        XCTAssertEqual(ResumeMerge.combine(confirmed: confirmed, continuationRaw: pieces.joined(), streaming: false), "Uno, dos, tres, cuatro, cinco, seis.")
    }

    func testInterruptionPersists() throws {
        var a = ChatArchive()
        a.newThread()
        a.append(ChatMessage(role: .user, text: "hola"))
        var reply = ChatMessage(role: .assistant, text: "Parcial")
        reply.interruption = Interruption(reason: "app_cerrada", duringThought: false)
        a.append(reply)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vn-\(UUID().uuidString).json")
        try a.save(to: url)
        let back = ChatArchive.load(from: url)
        XCTAssertEqual(back.active?.messages.last?.interruption?.reason, "app_cerrada")
        XCTAssertEqual(back.active?.messages.last?.text, "Parcial")
        // Archivos de la build 1/2 (sin el campo) se siguen leyendo.
        let old = #"{"threads":[{"id":"t","title":"x","createdAt":"2026-12-01T10:00:00Z","updatedAt":"2026-12-01T10:00:00Z","messages":[{"id":"m","role":"assistant","text":"hola","at":"2026-12-01T10:00:00Z"}]}],"activeID":"t"}"#
        try Data(old.utf8).write(to: url)
        XCTAssertEqual(ChatArchive.load(from: url).active?.messages.first?.text, "hola")
    }
}

final class ClockTests: XCTestCase {
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testBuenosAires() {
        let tz = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
        XCTAssertEqual(ClockLine.describe(now: date("2026-12-06T01:20:00Z"), timeZone: tz),
                       "sábado 5 de diciembre de 2026, 22:20, hora de Buenos Aires (UTC-3)")
    }

    func testOtherZonesAndOffsets() {
        let madrid = TimeZone(identifier: "Europe/Madrid")!
        XCTAssertEqual(ClockLine.describe(now: date("2026-07-01T10:05:00Z"), timeZone: madrid),
                       "miércoles 1 de julio de 2026, 12:05, hora de Madrid (UTC+2)")
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!
        XCTAssertEqual(ClockLine.offset(kolkata, at: date("2026-01-01T00:00:00Z")), "UTC+5:30")
        XCTAssertEqual(ClockLine.describe(now: date("2026-01-01T00:00:00Z"), timeZone: TimeZone(identifier: "UTC")!),
                       "jueves 1 de enero de 2026, 00:00, hora UTC (UTC)")
        XCTAssertEqual(ClockLine.zoneName(TimeZone(identifier: "America/New_York")!), "hora de New York")
    }

    func testDayChangesAcrossZones() {
        let d = date("2026-12-06T02:30:00Z")
        XCTAssertTrue(ClockLine.describe(now: d, timeZone: TimeZone(identifier: "America/Argentina/Buenos_Aires")!).hasPrefix("sábado 5 de diciembre"))
        XCTAssertTrue(ClockLine.describe(now: d, timeZone: TimeZone(identifier: "Europe/Madrid")!).hasPrefix("domingo 6 de diciembre"))
    }

    func testClockGoesAsSystemTurnBeforeLastUserMessage() {
        let clock = ClockLine.block(now: date("2026-12-06T01:20:00Z"), timeZone: TimeZone(identifier: "America/Argentina/Buenos_Aires")!)
        let msgs = [PromptMessage(role: .system, content: Persona.system), PromptMessage(role: .user, content: "a"),
                    PromptMessage(role: .assistant, content: "b"), PromptMessage(role: .user, content: "¿qué hora es?")]
        let p = Gemma4Template.render(msgs, edge: false, clock: clock)
        XCTAssertTrue(p.contains("<|turn>model\nb<turn|>\n<|turn>system\nFecha y hora actuales del iPhone (las pone la app en este mensaje): sábado 5 de diciembre de 2026, 22:20, hora de Buenos Aires (UTC-3).<turn|>\n<|turn>user\n¿qué hora es?<turn|>"))
        // Todo lo anterior queda igual que sin reloj (así el motor reutiliza lo ya procesado).
        let without = Gemma4Template.render(msgs, edge: false)
        let cut = without.range(of: "<|turn>user\n¿qué hora es?")!.lowerBound
        XCTAssertTrue(p.hasPrefix(String(without[..<cut])))
        XCTAssertEqual(p.components(separatedBy: "(las pone la app en este mensaje)").count - 1, 1)
    }

    func testPersonaTellsToUseTheClockAndNotInvent() {
        XCTAssertTrue(Persona.system.contains("Fecha y hora actuales del iPhone"))
        XCTAssertTrue(Persona.system.contains("nunca inventes"))
        XCTAssertFalse(Persona.system.contains("ver la fecha o la hora"), "ya no dice que no puede ver la hora")
    }

    func testClockNeverReachesDiagnostics() {
        // El registro no tiene campos de texto: aunque alguien pasara la línea del reloj como código, se redacta.
        let clock = ClockLine.describe(now: date("2026-12-06T01:20:00Z"), timeZone: TimeZone(identifier: "America/Argentina/Buenos_Aires")!)
        XCTAssertEqual(DiagEvent(kind: .reply, code: clock).code, "texto_redactado")
    }
}

final class DroppedNoticeTests: XCTestCase {
    func testNoticeAppearsInChatOnlyWhenItGrows() {
        var a = ChatArchive()
        a.newThread()
        a.append(ChatMessage(role: .user, text: "hola"))
        XCTAssertFalse(a.noteDropped(0, contextSize: 4096))
        XCTAssertTrue(a.noteDropped(2, contextSize: 4096))
        XCTAssertFalse(a.noteDropped(2, contextSize: 4096), "mismo número: no repite")
        XCTAssertTrue(a.noteDropped(5, contextSize: 4096))
        let notices = a.active!.messages.filter { $0.role == .notice }
        XCTAssertEqual(notices.count, 2)
        XCTAssertTrue(notices[0].text.contains("los 2 mensajes más viejos"))
        XCTAssertTrue(notices[0].text.contains("8192"))
        // Los avisos no entran al historial del modelo.
        XCTAssertEqual(a.active!.promptHistory.map(\.content), ["hola"])
        XCTAssertFalse(ChatArchive.droppedText(1, contextSize: 8192).contains("subí el contexto"))
    }
}
