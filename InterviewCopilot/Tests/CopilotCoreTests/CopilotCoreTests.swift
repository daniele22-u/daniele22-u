import XCTest
@testable import CopilotCore

final class QuestionDetectorTests: XCTestCase {
    let detector = QuestionDetector()

    func testItalianDirectQuestion() {
        let a = detector.assess("Puoi spiegarmi come funziona la tua architettura di deep learning?", hasPreviousAnswer: false)
        XCTAssertGreaterThanOrEqual(a.score, 0.55)
        XCTAssertEqual(a.hintedCategory, .technical)
    }

    func testEnglishImperativeWithoutQuestionMark() {
        let a = detector.assess("Tell me about a time you had a conflict with a teammate", hasPreviousAnswer: false)
        XCTAssertGreaterThanOrEqual(a.score, 0.55)
        XCTAssertEqual(a.hintedCategory, .behavioral)
    }

    func testCommentIsNotQuestion() {
        let a = detector.assess("Ok perfetto, noi lavoriamo molto con dati clinici e serie temporali.", hasPreviousAnswer: true)
        XCTAssertLessThan(a.score, 0.55)
    }

    func testSmallTalkIsLowScore() {
        let a = detector.assess("Ciao, mi senti?", hasPreviousAnswer: false)
        XCTAssertLessThan(a.score, 0.55)
    }

    func testShortFollowUp() {
        let a = detector.assess("Perché?", hasPreviousAnswer: true)
        XCTAssertGreaterThanOrEqual(a.score, 0.55)
        let b = detector.assess("Perché?", hasPreviousAnswer: false)
        XCTAssertLessThan(b.score, 0.55)
    }

    func testFollowUpDetection() {
        let a = detector.assess("Perché hai scelto proprio le hypergraph?", hasPreviousAnswer: true)
        XCTAssertGreaterThanOrEqual(a.score, 0.55)
        XCTAssertTrue(a.looksLikeFollowUp)
    }

    func testQuestionAfterComment() {
        let a = detector.assess("Interessante. Noi usiamo molto PyTorch. Come gestisci l'overfitting con pochi soggetti?", hasPreviousAnswer: false)
        XCTAssertGreaterThanOrEqual(a.score, 0.55)
    }
}

final class TurnEngineTests: XCTestCase {
    func testWaitsForSilenceThenTriggers() {
        let engine = TurnEngine()
        let t0 = Date(timeIntervalSince1970: 1000)
        engine.interviewerUpdate(text: "Puoi spiegarmi come", isFinal: false, at: t0)
        XCTAssertEqual(engine.tick(now: t0.addingTimeInterval(0.3)), .none)
        engine.interviewerUpdate(text: "Puoi spiegarmi come funziona la tua tesi?", isFinal: true, at: t0.addingTimeInterval(1.0))
        XCTAssertEqual(engine.tick(now: t0.addingTimeInterval(1.3)), .none, "nessuna risposta prima della pausa")
        guard case let .generate(q, reason, _) = engine.tick(now: t0.addingTimeInterval(2.0)) else {
            return XCTFail("doveva generare")
        }
        XCTAssertEqual(q, "Puoi spiegarmi come funziona la tua tesi?")
        XCTAssertEqual(reason, .confident)
        XCTAssertEqual(engine.tick(now: t0.addingTimeInterval(3.0)), .none, "non deve rigenerare")
    }

    func testClearQuestionTriggersFaster() {
        let engine = TurnEngine()
        let t0 = Date(timeIntervalSince1970: 1000)
        engine.interviewerUpdate(text: "Puoi spiegarmi come funziona la tua tesi?", isFinal: true, at: t0)
        guard case .generate = engine.tick(now: t0.addingTimeInterval(0.6)) else { return XCTFail("doveva partire dopo 0,55 s") }
    }

    func testDoesNotTriggerOnShortVagueText() {
        let engine = TurnEngine()
        let t0 = Date(timeIntervalSince1970: 1000)
        engine.interviewerUpdate(text: "Allora", isFinal: true, at: t0)
        XCTAssertEqual(engine.tick(now: t0.addingTimeInterval(5)), .none)
    }

    func testContextUpdateRegenerates() {
        let engine = TurnEngine()
        let t0 = Date(timeIntervalSince1970: 1000)
        engine.interviewerUpdate(text: "Come hai validato il modello?", isFinal: true, at: t0)
        guard case .generate = engine.tick(now: t0.addingTimeInterval(1.0)) else { return XCTFail() }
        engine.interviewerUpdate(text: "In particolare tra soggetti diversi, intendo cross-subject.", isFinal: true, at: t0.addingTimeInterval(2.0))
        guard case let .generate(_, reason, _) = engine.tick(now: t0.addingTimeInterval(3.0)) else { return XCTFail() }
        XCTAssertEqual(reason, .contextUpdate)
    }

    func testUserSpeechClosesTurn() {
        let engine = TurnEngine()
        let t0 = Date(timeIntervalSince1970: 1000)
        engine.interviewerUpdate(text: "Qual è il tuo punto di forza?", isFinal: true, at: t0)
        guard case .generate = engine.tick(now: t0.addingTimeInterval(1.0)) else { return XCTFail() }
        engine.userUpdate(text: "Direi la capacità di analisi dei dati", isFinal: true, at: t0.addingTimeInterval(2))
        engine.interviewerUpdate(text: "E il tuo punto debole?", isFinal: true, at: t0.addingTimeInterval(6))
        XCTAssertEqual(engine.currentTurnText, "E il tuo punto debole?")
        guard case let .generate(q, reason, _) = engine.tick(now: t0.addingTimeInterval(7)) else { return XCTFail() }
        XCTAssertEqual(q, "E il tuo punto debole?")
        XCTAssertEqual(reason, .confident)
    }

    func testModelSkipPreventsRepeat() {
        let engine = TurnEngine()
        let t0 = Date(timeIntervalSince1970: 1000)
        engine.interviewerUpdate(text: "Noi qui lavoriamo soprattutto su progetti di imaging clinico con ospedali", isFinal: true, at: t0)
        guard case let .generate(q, reason, _) = engine.tick(now: t0.addingTimeInterval(2.5)) else {
            // Battuta senza indizi di domanda: puo' anche non essere sottoposta. Va bene.
            return
        }
        XCTAssertEqual(reason, .ambiguous)
        engine.modelSkipped(text: q)
        XCTAssertEqual(engine.tick(now: t0.addingTimeInterval(4)), .none)
    }
}

final class AnswerStreamParserTests: XCTestCase {
    func testHeaderThenAnswerAcrossChunks() {
        var p = AnswerStreamParser()
        XCTAssertEqual(p.append("[[TYPE=tech"), "")
        XCTAssertEqual(p.append("nical; GROUNDED=yes]]\nNella mia"), "Nella mia")
        XCTAssertEqual(p.append(" tesi"), " tesi")
        XCTAssertEqual(p.category, .technical)
        XCTAssertEqual(p.grounding, .grounded)
        XCTAssertEqual(p.answer, "Nella mia tesi")
    }

    func testSkip() {
        var p = AnswerStreamParser()
        p.append("[[TYPE=comment; SKIP]]")
        XCTAssertTrue(p.isSkip)
        XCTAssertEqual(p.append("altro"), "")
    }

    func testMissingHeader() {
        var p = AnswerStreamParser()
        XCTAssertEqual(p.append("Certo, nel mio progetto"), "Certo, nel mio progetto")
        XCTAssertNil(p.category)
    }
}

final class StreamDecoderTests: XCTestCase {
    func testSSEParsing() {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "event: content_block_delta"))
        XCTAssertNil(parser.feed(line: #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Ciao"}}"#))
        let event = parser.feed(line: "")
        XCTAssertEqual(event?.event, "content_block_delta")
        XCTAssertEqual(AnthropicStreamDecoder.decode(event!), .text("Ciao"))
    }

    func testOpenAIDecoding() {
        let e = SSEEvent(event: nil, data: #"{"choices":[{"delta":{"content":"Hello"},"finish_reason":null}]}"#)
        XCTAssertEqual(OpenAIStreamDecoder.decode(e), .text("Hello"))
        XCTAssertEqual(OpenAIStreamDecoder.decode(SSEEvent(event: nil, data: "[DONE]")), .done(stopReason: nil))
    }

    func testAnthropicRefusal() {
        let e = SSEEvent(event: "message_delta", data: #"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#)
        if case .error = AnthropicStreamDecoder.decode(e) {} else { XCTFail() }
    }

    func testDeepgramAssembler() {
        var asm = DeepgramUtteranceAssembler()
        let interim = DeepgramMessageParser.parse(#"{"type":"Results","is_final":false,"speech_final":false,"channel":{"alternatives":[{"transcript":"come stai","confidence":0.8,"languages":["it"]}]}}"#)
        XCTAssertEqual(asm.consume(interim)?.isFinal, false)
        let final = DeepgramMessageParser.parse(#"{"type":"Results","is_final":true,"speech_final":true,"channel":{"alternatives":[{"transcript":"come stai oggi?","confidence":0.9,"languages":["it"]}]}}"#)
        let u = asm.consume(final)
        XCTAssertEqual(u?.text, "come stai oggi?")
        XCTAssertEqual(u?.isFinal, true)
        XCTAssertEqual(u?.language, .italian)
    }
}

final class ModelChainTests: XCTestCase {
    func testResolve() {
        XCTAssertEqual(ModelChain.resolve(provider: .gemini, modelField: "auto").first, "gemini-3.8-flash")
        XCTAssertEqual(ModelChain.resolve(provider: .gemini, modelField: " a , b,a "), ["a", "b"])
        XCTAssertEqual(ModelChain.resolve(provider: .openAI, modelField: "gpt-x"), ["gpt-x"])
        XCTAssertEqual(ModelChain.resolve(provider: .gemini, modelField: "auto", preferSpeed: true).first, "gemini-3.5-flash-lite")
        let single = ModelChain.resolve(provider: .gemini, modelField: "gemini-3.6-flash")
        XCTAssertEqual(single.first, "gemini-3.6-flash")
        XCTAssertGreaterThan(single.count, 1)
        XCTAssertEqual(single.filter { $0 == "gemini-3.6-flash" }.count, 1)
    }

    func testCooldownOrder() {
        let c = ModelCooldown()
        let now = Date()
        c.penalize("a", for: 60, now: now)
        XCTAssertEqual(c.order(["a", "b", "c"], now: now), ["b", "c", "a"])
        XCTAssertEqual(c.order(["a", "b"], now: now.addingTimeInterval(120)), ["a", "b"])
    }
}

final class MiscTests: XCTestCase {
    func testEchoDeduplication() {
        let d = EchoDeduplicator()
        let now = Date()
        d.recordSystem("Puoi parlarmi della tua esperienza con le reti neurali su grafo?", at: now)
        XCTAssertTrue(d.isEcho(micText: "parlarmi della tua esperienza con le reti neurali", at: now.addingTimeInterval(1)))
        XCTAssertFalse(d.isEcho(micText: "Certo, nella mia tesi ho usato una rete ipergrafica", at: now.addingTimeInterval(1)))
    }

    func testLanguageDetection() {
        XCTAssertEqual(TextUtilities.detectLanguage("Can you walk me through your thesis project?"), .english)
        XCTAssertEqual(TextUtilities.detectLanguage("Puoi parlarmi del tuo progetto di tesi?"), .italian)
    }

    func testPromptContainsProfileAndRules() {
        let builder = PromptBuilder()
        let req = AnswerRequest(question: "Why hypergraphs?", language: .english, trigger: .confident, hintedCategory: .followUp, looksLikeFollowUp: true, length: .medium, style: .shorter, fallbackLanguage: .italian)
        let prompt = builder.makePrompt(knowledgeBase: .initial, request: req, transcript: [], history: [])
        XCTAssertTrue(prompt.system.contains("HyperSTNet"))
        XCTAssertTrue(prompt.system.contains("NON inventare"))
        XCTAssertTrue(prompt.messages[0].content.contains("inglese"))
        XCTAssertTrue(prompt.messages[0].content.contains("PIÙ BREVE"))
    }

    func testSettingsDecodingIsTolerant() throws {
        let json = #"{"llmProvider":"ollama","llmModel":"llama3.1:8b"}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.llmProvider, .ollama)
        XCTAssertEqual(s.llmBaseURL, LLMProviderKind.ollama.defaultBaseURL)
        XCTAssertEqual(s.answerLength, .medium)
    }
}
