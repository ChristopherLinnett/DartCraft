import CraftBridge
import Foundation
import Testing

@testable import dart_craft

/// What an engine was asked, in order.
private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [(method: String, params: String)] = []

    var all: [(method: String, params: String)] { lock.withLock { held } }

    func note(_ method: String, _ params: String) { lock.withLock { held.append((method, params)) } }
}

private let answer = """
    {"request":{"comp":"Main"},"requestText":"the request text","contentWidth":320,"contentHeight":180}
    """

/// A preview's requests as the engine answers them itself, with an engine that records what it is asked.
@Suite struct EnginePreviewRequestsTests {
    private func requests(_ asked: Asked, reply: String = answer) -> EnginePreviewRequests {
        EnginePreviewRequests { method, params in
            asked.note(method, params)
            return reply
        }
    }

    private func fields(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func `the engine's own method is asked, with the source's fields and the frame's time and box`() async throws
    {
        let asked = Asked()
        let params = try await requests(asked).previewParams(
            source: Data(#"{"comp":"Main"}"#.utf8), seconds: 1.5, width: 640, height: 360)
        let call = try #require(asked.all.first)
        #expect(asked.all.count == 1)
        #expect(call.method == "previewRequest")
        #expect(call.params == #"{"comp":"Main","time":1.5,"width":640,"height":360}"#)
        #expect(params.params == "the request text")
        #expect(params.contentWidth == 320)
        #expect(params.contentHeight == 180)
    }

    @Test func `a request is asked on the turn it is given, and in order where it is given none`() async throws {
        let turns = Shared<[PreviewTurn]>([])
        let requests = EnginePreviewRequests { _, _, turn in
            turns.change { $0.append(turn) }
            return answer
        }
        let source = Data("{}".utf8)
        for turn in [PreviewTurn.unlessBusy, .inOrder] {
            _ = try await requests.previewParams(source: source, seconds: 0, width: 1, height: 1, turn: turn)
        }
        _ = try await requests.previewParams(source: source, seconds: 0, width: 1, height: 1)
        #expect(turns.value == [.unlessBusy, .inOrder, .inOrder])
    }

    @Test func `the method is previewRequest, the name the parent's SDKs send`() {
        #expect(previewRequestMethod == "previewRequest")
    }

    @Test func `a source with no field asks for the active composition with the time and box alone`() async throws {
        let asked = Asked()
        _ = try await requests(asked).previewParams(source: Data("{}".utf8), seconds: 0, width: 10, height: 20)
        #expect(try #require(asked.all.first).params == #"{"time":0.0,"width":10,"height":20}"#)
    }

    @Test func `a time reaches the engine as the double the pacer chose, at every rate a composition has`() async throws
    {
        let asked = Asked()
        let times: [Double] = [
            1001.0 / 24000, 1.0 / 24, 1001.0 / 30000, 1.0 / 30, 1.0 / 60, 7 * 1001.0 / 24000, 299.0 / 30,
        ]
        for time in times {
            _ = try await requests(asked).previewParams(source: Data("{}".utf8), seconds: time, width: 1, height: 1)
        }
        let sent = try asked.all.map { try #require(try fields($0.params)["time"] as? Double) }
        #expect(sent == times)
    }

    @Test func `bytes that are no text in braces are refused as invalid parameters, and nothing is asked`() async {
        func inBraces(_ bytes: [UInt8]) -> Data { Data([0x7B] + bytes + [0x7D]) }
        let texts = [
            "", " ", "{", "}", "}{", "[1]", "5", "null", "\"comp\"", "{}x", "x{}", "{}\u{0}", "\u{0}{}", "\u{FEFF}{}",
            "\u{A0}{}",
        ]
        var refused = Dictionary(uniqueKeysWithValues: texts.map { ($0, Data($0.utf8)) })
        refused["UTF-16, the low byte first"] = #"{"comp":1}"#.data(using: .utf16LittleEndian)
        refused["UTF-16, the high byte first"] = #"{"comp":1}"#.data(using: .utf16BigEndian)
        refused["a byte that is no UTF-8"] = inBraces([0x22, 0xFF, 0x22, 0x3A, 0x31])
        refused["a surrogate written as UTF-8"] = inBraces([0x22, 0xED, 0xA0, 0x80, 0x22, 0x3A, 0x31])
        refused["a space written too long"] = inBraces([0xC0, 0xA0])
        #expect(refused.count == texts.count + 5)
        for (what, bytes) in refused {
            let asked = Asked()
            await #expect(throws: CraftError.InvalidParams(detail: "a preview's source is no JSON object"), "\(what)") {
                _ = try await requests(asked).previewParams(source: bytes, seconds: 0, width: 1, height: 1)
            }
            #expect(asked.all.isEmpty, "\(what)")
        }
    }

    @Test func `a source's fields reach the engine as the text they are, with the frame's after them`() async throws {
        func asked(_ source: String) async throws -> String? {
            // A slice, whose first index is not 0, as a part of a larger buffer is.
            let bytes = Data(("xx" + source).utf8).dropFirst(2)
            let asked = Asked()
            _ = try await requests(asked).previewParams(source: bytes, seconds: 0, width: 1, height: 1)
            return asked.all.first?.params
        }
        let deep = String(repeating: "[", count: 20_000) + String(repeating: "]", count: 20_000)
        let held = [
            #""comp":"Main""#, " \"b\" : 1.0 ,\r\n\t\"a\" : [ -0 ] ", #""comp":12345678901234567890"#,
            #""comp":"\ud800""#, "\"comp\":\"\u{1F600}\"",
            // Whether these are JSON, and which of two values a key has, is the engine's to say.
            #""time":9,"comp":1,"comp":2"#, "comp: 1", "},{", "\u{A0}", "\u{301}", "\"more\":\(deep)",
        ]
        for fields in held {
            #expect(try await asked(" \r\n\t{\(fields)}\t\n\r ") == #"{\#(fields),"time":0.0,"width":1,"height":1}"#)
        }
        for nothing in ["", " ", " \t\r\n"] {
            #expect(try await asked("{\(nothing)}") == #"{\#(nothing)"time":0.0,"width":1,"height":1}"#)
        }
    }

    @Test func `a time that is no finite number is refused as invalid parameters, and nothing is asked`() async {
        for bad in [Double.nan, Double.infinity, -Double.infinity] {
            let asked = Asked()
            await #expect(throws: CraftError.InvalidParams(detail: "a preview's time is no finite number")) {
                _ = try await requests(asked).previewParams(source: Data("{}".utf8), seconds: bad, width: 1, height: 1)
            }
            #expect(asked.all.isEmpty)
        }
    }

    @Test func `an answer is read by its three fields, whatever else it holds`() async throws {
        let gained = #"{"contentWidth":320.0,"zoom":2,"requestText":"","request":null,"contentHeight":180}"#
        let params = try await requests(Asked(), reply: gained).previewParams(
            source: Data("{}".utf8), seconds: 0, width: 1, height: 1)
        #expect(params.params.isEmpty && params.contentWidth == 320 && params.contentHeight == 180)
    }

    @Test
    func `an answer without the request and the pixel size is the internal kind, in the parent's own words`()
        async
    {
        func answer(_ text: String = "\"r\"", width: String = "1", height: String = "1") -> String {
            #"{"requestText":\#(text),"contentWidth":\#(width),"contentHeight":\#(height)}"#
        }
        let shapeless =
            ["", "no", "[]", "null", "{}", answer("1"), answer("null"), answer("true")]
            + ["\"320\"", "1.5", "true", "null", "3000000000"].flatMap { [answer(width: $0), answer(height: $0)] }
            + [#"{"requestText":"r","contentWidth":1}"#, #"{"contentWidth":1,"contentHeight":1}"#]
        let words = "the engine's `previewRequest` answered a document without a request and a pixel size"
        for reply in shapeless {
            await #expect(throws: CraftError.Internal(detail: words), "\(reply)") {
                _ = try await requests(Asked(), reply: reply).previewParams(
                    source: Data("{}".utf8), seconds: 0, width: 1, height: 1)
            }
        }
    }

    @Test func `what the engine refuses with reaches the caller as it is`() async {
        let refusal = CraftError.InvalidParams(detail: "a box with a side below 1")
        let failing = EnginePreviewRequests { _, _ in throw refusal }
        await #expect(throws: refusal) {
            _ = try await failing.previewParams(source: Data("{}".utf8), seconds: 0, width: 0, height: 0)
        }
    }
}
