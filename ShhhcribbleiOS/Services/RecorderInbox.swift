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

    static let keepAudioKey = "recorderKeepAudio"
    static let minimumGap: TimeInterval = 60

    @Published private(set) var lastChecked: Date?
    @Published private(set) var lastMessage: String?
    @Published private(set) var checking = false
    /// The mailbox address and token, shared with the Mac through iCloud
    /// Keychain (the core's `MailboxCredentials`). Read again whenever the
    /// app comes to the front, since iCloud may have brought them meanwhile.
    @Published private(set) var credentials: (url: URL, token: String)?

    private init() {
        credentials = MailboxCredentials.load()
    }

    var keepAudio: Bool {
        get { UserDefaults.standard.object(forKey: Self.keepAudioKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.keepAudioKey); objectWillChange.send() }
    }

    var isConfigured: Bool { credentials != nil }
    var mailboxHost: String? { credentials?.url.host }

    func refreshCredentials() {
        let now = MailboxCredentials.load()
        if now?.url != credentials?.url || now?.token != credentials?.token { credentials = now }
    }

    /// Set up by hand on this iPhone. Saved to iCloud Keychain, so it reaches
    /// the Mac too. Returns what went wrong, in words, or nil.
    func saveByHand(address: String, token: String) -> String? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.host != nil else {
            return "Enter the mailbox address, starting with https://"
        }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Enter the receiver token."
        }
        do {
            try MailboxCredentials.save(url: url, token: token)
        } catch {
            return error.localizedDescription
        }
        refreshCredentials()
        Task { await check() }
        return nil
    }

    /// Forgets the mailbox on every device the shared item reached.
    func forget() {
        MailboxCredentials.remove()
        credentials = nil
        lastMessage = nil
        lastChecked = nil
    }

    /// Before iCloud Keychain the phone kept the address in UserDefaults and
    /// the token in its own Keychain item. Move a usable pair over once, then
    /// drop the old copies either way.
    private func retireOldStorage() {
        let oldURL = UserDefaults.standard.string(forKey: "recorderMailboxURL")
        let oldToken = LegacyRecorderToken.value
        if oldURL != nil || oldToken != nil {
            MailboxCredentials.migrate(legacyURL: oldURL, legacyToken: oldToken)
            UserDefaults.standard.removeObject(forKey: "recorderMailboxURL")
            LegacyRecorderToken.remove()
            refreshCredentials()
        }
    }

    /// Recordings' audio, on this iPhone only (never synced), next to the
    /// library in the App Group.
    static var audioFolder: URL {
        LibraryLocation.databaseURL().deletingLastPathComponent()
            .appendingPathComponent("RecorderAudio", isDirectory: true)
    }

    private func makeReceiver() -> RecorderReceiver? {
        guard let (url, token) = credentials else { return nil }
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
        retireOldStorage()
        makeReceiver()?.purgeExpiredAudio()
        Task { await check() }
    }

    /// When the app comes to the front.
    func appBecameActive() {
        refreshCredentials()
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
        refreshCredentials()
        guard let (url, token) = credentials else { return "No mailbox set up yet." }
        do {
            try await MailboxClient(baseURL: url, token: token).health()
            return "Connected."
        } catch {
            return error.localizedDescription
        }
    }
}

/// The token's old home on this iPhone, read once to move it to iCloud
/// Keychain, then removed.
private enum LegacyRecorderToken {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.shhhcribble.ios.mailbox",
            kSecAttrAccount as String: "receiver-token",
        ]
    }

    static var value: String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        return text
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}
