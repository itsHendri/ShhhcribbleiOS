import Foundation
import Security
import ShhhcribbleCore

/// The phone's side of the pocket recorder: where the mailbox is, when to
/// look, and what the last look found. The flow itself is the core's
/// `RecorderReceiver`, the same one the Mac runs, so a recording fetched by
/// both ends up as one note (its id is the recording id).
///
/// Looks at launch and whenever the app comes to the front (at most once a
/// minute), and from Settings › Pocket recorder › Check Now. iOS gives the
/// app no time in the background for this, so a recording made while the
/// phone is in a pocket arrives the next time the app is opened, or through
/// the Mac and iCloud sync.
@MainActor
final class RecorderInbox: ObservableObject {
    static let shared = RecorderInbox()

    static let urlKey = "recorderMailboxURL"
    static let keepAudioKey = "recorderKeepAudio"
    static let minimumGap: TimeInterval = 60

    @Published private(set) var lastChecked: Date?
    @Published private(set) var lastMessage: String?
    @Published private(set) var checking = false
    /// Bumped when the token changes, so Settings redraws.
    @Published private(set) var tokenVersion = 0

    private init() {}

    var mailboxAddress: String {
        get { UserDefaults.standard.string(forKey: Self.urlKey) ?? "" }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.urlKey)
            objectWillChange.send()
        }
    }

    var mailboxURL: URL? {
        guard let url = URL(string: mailboxAddress), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    var keepAudio: Bool {
        get { UserDefaults.standard.object(forKey: Self.keepAudioKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.keepAudioKey); objectWillChange.send() }
    }

    var hasToken: Bool { RecorderToken.value != nil }
    var isConfigured: Bool { mailboxURL != nil && hasToken }

    func saveToken(_ token: String) {
        RecorderToken.value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        tokenVersion += 1
    }

    func forgetToken() {
        RecorderToken.value = nil
        tokenVersion += 1
    }

    /// Recordings' audio, on this iPhone only (never synced), next to the
    /// library in the App Group.
    static var audioFolder: URL {
        LibraryLocation.databaseURL().deletingLastPathComponent()
            .appendingPathComponent("RecorderAudio", isDirectory: true)
    }

    private func makeReceiver() -> RecorderReceiver? {
        guard let url = mailboxURL, let token = RecorderToken.value else { return nil }
        return RecorderReceiver(
            store: SharedLibrary.store,
            mailbox: MailboxClient(baseURL: url, token: token),
            audioFolder: Self.audioFolder,
            keepAudio: { UserDefaults.standard.object(forKey: RecorderInbox.keepAudioKey) as? Bool ?? true },
            transcribe: { url in try await TranscriptionService.shared.transcribeForRecorder(url) },
            // The phone's own finishing: shared dictionary, on-device
            // cleanup when it is on, then the filler filter.
            clean: { text, _ in await TextFinisher.finish(text).text })
    }

    /// At launch: let go of audio past its 30 days, then look.
    func start() {
        makeReceiver()?.purgeExpiredAudio()
        Task { await check() }
    }

    /// When the app comes to the front.
    func appBecameActive() {
        if let last = lastChecked, Date().timeIntervalSince(last) < Self.minimumGap { return }
        Task { await check() }
    }

    /// One look at the mailbox. Says what it found when something came in.
    @discardableResult
    func check(fromButton: Bool = false) async -> RecorderReceiver.Report? {
        guard !checking, let receiver = makeReceiver() else { return nil }
        checking = true
        defer { checking = false }
        let report = await receiver.checkNow()
        lastChecked = Date()
        lastMessage = Self.words(for: report)
        if report.received > 0 {
            ToastManager.shared.show(
                report.received == 1 ? "1 new note from the recorder" : "\(report.received) new notes from the recorder",
                systemImage: "tray.and.arrow.down.fill")
        } else if fromButton, let message = lastMessage {
            ToastManager.shared.show(message, systemImage: report.failed.isEmpty ? "checkmark" : "exclamationmark.triangle")
        }
        return report
    }

    static func words(for report: RecorderReceiver.Report) -> String {
        if let problem = report.failed.first { return problem }
        var parts: [String] = []
        if report.received > 0 {
            parts.append(report.received == 1 ? "1 new note from the recorder." : "\(report.received) new notes from the recorder.")
        }
        if report.skipped > 0 {
            parts.append(report.skipped == 1
                ? "1 short recording had no speech and was left out."
                : "\(report.skipped) short recordings had no speech and were left out.")
        }
        return parts.isEmpty ? "Nothing waiting." : parts.joined(separator: " ")
    }

    /// For the Test Connection button.
    func testConnection() async -> String {
        guard let url = mailboxURL else { return "Enter the mailbox address, starting with https://" }
        guard let token = RecorderToken.value else { return "Enter the receiver token." }
        do {
            try await MailboxClient(baseURL: url, token: token).health()
            return "Connected."
        } catch {
            return error.localizedDescription
        }
    }
}

/// The one secret the app holds: the token for the user's own mailbox. In
/// the Keychain, on this iPhone only, never in UserDefaults, a file or a log.
enum RecorderToken {
    private static let service = "com.shhhcribble.ios.mailbox"
    private static let account = "receiver-token"

    static var value: String? {
        get {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data, let text = String(data: data, encoding: .utf8),
                  !text.isEmpty else { return nil }
            return text
        }
        set {
            let base: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(base as CFDictionary)
            guard let newValue, !newValue.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(newValue.utf8)
            // Readable after the first unlock, so a look right after a
            // restart works; never moved to another device by a backup.
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
