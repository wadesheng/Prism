import Foundation

enum WorkspaceSearch {
    struct Results {
        let assets: [Asset]
        let accounts: [Account]
        let institutions: [Institution]

        var isEmpty: Bool {
            assets.isEmpty && accounts.isEmpty && institutions.isEmpty
        }
    }

    static func matches(query: String, fields: [String]) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }

        return fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    static func matches(
        query: String,
        account: Account,
        in snapshot: LedgerSnapshot
    ) -> Bool {
        guard !account.isArchived else { return false }
        return matches(
            query: normalizedLedgerName(query),
            fields: accountFields(account, in: snapshot)
        )
    }

    static func matches(query: String, institution: Institution) -> Bool {
        guard !institution.isArchived else { return false }
        return matches(query: normalizedLedgerName(query), fields: [institution.name])
    }

    static func matches(
        query: String,
        asset: Asset,
        in snapshot: LedgerSnapshot
    ) -> Bool {
        guard !asset.isArchived else { return false }
        var fields = [
            asset.name,
            asset.category.displayName,
            asset.category.rawValue
        ]
        if let accountID = asset.accountID,
           let account = snapshot.accounts.first(where: {
               $0.id == accountID && !$0.isArchived
           }) {
            fields += accountFields(account, in: snapshot)
        }
        return matches(query: normalizedLedgerName(query), fields: fields)
    }

    static func results(query: String, in snapshot: LedgerSnapshot) -> Results {
        Results(
            assets: snapshot.portfolio.activeAssets.filter {
                matches(query: query, asset: $0, in: snapshot)
            },
            accounts: snapshot.accounts.filter {
                matches(query: query, account: $0, in: snapshot)
            },
            institutions: snapshot.institutions.filter {
                matches(query: query, institution: $0)
            }
        )
    }

    private static func accountFields(
        _ account: Account,
        in snapshot: LedgerSnapshot
    ) -> [String] {
        var fields = [
            account.name,
            account.type.displayName,
            account.type.rawValue,
            account.purpose.displayName,
            account.purpose.rawValue
        ]
        if let institutionID = account.institutionID,
           let institution = snapshot.institutions.first(where: {
               $0.id == institutionID && !$0.isArchived
           }) {
            fields.append(institution.name)
        }
        return fields
    }
}
