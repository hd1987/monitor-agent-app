import Combine
import Foundation

final class QuotaSettings: ObservableObject {
    static let shared = QuotaSettings()

    @Published var claudeExpirationDate: Date? {
        didSet { persist(claudeExpirationDate, forKey: Keys.claudeExpirationDate) }
    }

    @Published var codexExpirationDate: Date? {
        didSet { persist(codexExpirationDate, forKey: Keys.codexExpirationDate) }
    }

    @Published var cursorQuotaEnabled: Bool {
        didSet { defaults.set(cursorQuotaEnabled, forKey: Keys.cursorQuotaEnabled) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        claudeExpirationDate = defaults.object(forKey: Keys.claudeExpirationDate) as? Date
        codexExpirationDate = defaults.object(forKey: Keys.codexExpirationDate) as? Date
        cursorQuotaEnabled = defaults.object(forKey: Keys.cursorQuotaEnabled) as? Bool ?? false
    }

    func isEnabled(_ provider: QuotaProviderID) -> Bool {
        switch provider {
        case .claude, .codex: return expirationDate(for: provider) != nil
        case .cursor: return cursorQuotaEnabled
        }
    }

    func expirationDate(for provider: QuotaProviderID) -> Date? {
        switch provider {
        case .claude: return claudeExpirationDate
        case .codex: return codexExpirationDate
        case .cursor: return nil
        }
    }

    private func persist(_ date: Date?, forKey key: String) {
        if let date {
            defaults.set(date, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private enum Keys {
        static let claudeExpirationDate = "quotaClaudeExpirationDate"
        static let codexExpirationDate = "quotaCodexExpirationDate"
        static let cursorQuotaEnabled = "quotaCursorEnabled"
    }
}

struct ExpirationDraft {
    private var original: Date?
    var date: Date?

    var isEdited: Bool { date != original }

    mutating func synchronize(_ saved: Date?) {
        if !isEdited { date = saved }
        original = saved
    }

    mutating func reset(_ saved: Date?) {
        original = saved
        date = saved
    }
}

struct ExpirationChange: Equatable {
    let provider: QuotaProviderID
    let previous: Date
    let updated: Date

    static func nextMonth(after date: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(byAdding: .month, value: 1, to: calendar.startOfDay(for: date))
            .map { calendar.startOfDay(for: $0) }
    }
}

extension QuotaSettings {
    @discardableResult
    func replaceExpiration(
        for provider: QuotaProviderID, expected: Date, with updated: Date
    ) -> ExpirationChange? {
        guard expirationDate(for: provider) == expected else { return nil }
        guard updated != expected else { return nil }
        switch provider {
        case .claude: claudeExpirationDate = updated
        case .codex: codexExpirationDate = updated
        case .cursor: return nil
        }
        return ExpirationChange(provider: provider, previous: expected, updated: updated)
    }
}
