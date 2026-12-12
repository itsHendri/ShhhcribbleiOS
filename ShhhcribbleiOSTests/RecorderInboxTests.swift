import XCTest
import ShhhcribbleCore
@testable import ShhhcribbleiOS

/// The core's recorder receiver, run the way the phone runs it: the phone's
/// own file transcription and finishing, against a stand-in mailbox.
@MainActor
final class RecorderInboxTests: XCTestCase {

    /// A mailbox in memory: serves files from disk, remembers deletes.
    final class FakeMailbox: Mailbox, @unchecked Sendable {
        var items: [MailboxItem]
        let files: [String: URL]
        var deleted: [String] = []
        init(_ files: [String: URL]) {
            self.files = files
            self.items = files.keys.sorted().map { MailboxItem(id: $0) }
        }
        func list() async throws -> [MailboxItem] { items.filter { !deleted.contains($0.id) } }
        func download(_ item: MailboxItem, to destination: URL) async throws {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: files[item.id]!, to: destination)
        }
        func delete(id: String) async throws { deleted.append(id) }
    }

    private func receiver(_ store: TranscriptStore, _ mailbox: FakeMailbox, audio: URL) -> RecorderReceiver {
        RecorderReceiver(
            store: store, mailbox: mailbox, audioFolder: audio,
            transcribe: { url in try await TranscriptionService.shared.transcribeForRecorder(url) },
            clean: { text, _ in await TextFinisher.finish(text).text })
    }

    func testARecordingBecomesOneNoteAndLeavesTheMailbox() async throws {
        let clip = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "spoken-clip", withExtension: "wav"))
        let store = TranscriptStore(path: ":memory:")
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let id = UUID().uuidString
        let mailbox = FakeMailbox([id: clip])

        let first = await receiver(store, mailbox, audio: audio).checkNow()
        XCTAssertEqual(first.received, 1, "failed: \(first.failed)")
        let note = try XCTUnwrap(store.notes.first { $0.id == RecorderReceiver.noteID(forRecording: id) })
        XCTAssertEqual(note.origin, .recorder)
        XCTAssertTrue(note.text.lowercased().contains("dentist"), note.text)
        XCTAssertEqual(mailbox.deleted, [id])

        // The same recording again (the Mac fetched it too): still one note.
        let again = FakeMailbox([id: clip])
        let second = await receiver(store, again, audio: audio).checkNow()
        XCTAssertEqual(second.received, 0)
        XCTAssertEqual(store.notes.filter { $0.origin == .recorder }.count, 1)
    }

    func testReportWords() {
        var report = RecorderReceiver.Report()
        XCTAssertEqual(RecorderInbox.words(for: report), "Nothing waiting.")
        report.received = 2
        report.skipped = 1
        XCTAssertEqual(RecorderInbox.words(for: report),
                       "2 new notes from the recorder. 1 short recording had no speech and was left out.")
    }
}
