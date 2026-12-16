import EngineCore
import Foundation
import Testing

@Suite struct NoticesTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func theSameNoticeAgainJoinsTheOneThereAndMovesUp() {
        var list: [Notice] = []
        list = NoticeList.adding(Notice(date: start, title: "Note failed", detail: "Codex failed", folder: "/rec/a"), to: list, now: start)
        list = NoticeList.adding(Notice(date: start + 10, title: "Disk almost full"), to: list, now: start + 10)
        list = NoticeList.adding(Notice(date: start + 20, title: "Note failed", detail: "Codex failed", folder: "/rec/a"), to: list, now: start + 20)
        #expect(list.map(\.title) == ["Note failed", "Disk almost full"])
        #expect(list[0].count == 2)
        // Another recording is another notice
        list = NoticeList.adding(Notice(date: start + 30, title: "Note failed", detail: "Codex failed", folder: "/rec/b"), to: list, now: start + 30)
        #expect(list.count == 3)
        // Read long ago: a new one, not joined
        var old = list
        old[0].read = true
        old = NoticeList.adding(Notice(date: start + 30 + 7200, title: "Note failed", detail: "Codex failed", folder: "/rec/b"), to: old, now: start + 7300)
        #expect(old.count == 4)
    }

    @Test func theListKeepsTheLastMonthAndAtMostSixty() {
        let many = (0..<80).map { Notice(date: start + Double($0), title: "N\($0)") }.reversed()
        #expect(NoticeList.pruned(Array(many), now: start + 100).count == 60)
        let stale = [Notice(date: start, title: "Old")]
        #expect(NoticeList.pruned(stale, now: start + 31 * 86400).isEmpty)
    }

    @Test func savedAndReadBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notices-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let list = [Notice(title: "The call's audio isn't arriving", detail: "Example", folder: "/rec/a", action: .showRecording)]
        try NoticeList.save(list, to: url)
        let back = NoticeList.load(from: url)
        #expect(back.map(\.title) == list.map(\.title))
        #expect(back.first?.action == .showRecording)
        #expect(NoticeList.load(from: url.appendingPathExtension("missing")).isEmpty)
    }

    @Test func aCallWithoutItsSoundForTwoMinutesIsNoticedOnceAndItsReturnToo() {
        var watch = CallAudioWatch(start: start)
        #expect(watch.update(count: 0, callOn: true, now: start + 60) == .none)
        #expect(watch.update(count: 0, callOn: true, now: start + 121) == .stopped)
        #expect(watch.update(count: 0, callOn: true, now: start + 200) == .none)
        #expect(watch.update(count: 5, callOn: true, now: start + 205) == .back)
        #expect(watch.update(count: 9, callOn: true, now: start + 210) == .none)
        // No call on the microphone (not a call, or it ended): silence is fine
        #expect(watch.update(count: 9, callOn: false, now: start + 600) == .none)
        #expect(watch.update(count: 9, callOn: true, now: start + 650) == .none)
        #expect(watch.update(count: 9, callOn: true, now: start + 721) == .stopped)
        // A new piece of the recording starts from zero: not a return, until its sound arrives
        #expect(watch.update(count: 0, callOn: true, now: start + 730) == .none)
        #expect(watch.update(count: 3, callOn: true, now: start + 733) == .back)
    }

    @Test func aMessageSplitsIntoTitleAndDetail() {
        let split = NoticeList.parts(of: "Disk almost full: 9 GB free. Below 20 GB macOS cleans up. Free some space.")
        #expect(split.title == "Disk almost full: 9 GB free")
        #expect(split.detail == "Below 20 GB macOS cleans up. Free some space.")
        #expect(NoticeList.parts(of: "The microphone isn't being saved: no space").detail == nil)
    }
}
