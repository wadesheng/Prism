import Foundation

enum WorkspaceSearch {
    struct Results {
        let assets: [Asset]
        let accounts: [Account]
        let institutions: [Institution]
        let reconciliationRecords: [ReconciliationRecord]
        let securitiesReconciliationRecords:
            [SecuritiesReconciliationRecord]
        let reconciliationMappingTemplates: [ReconciliationMappingTemplateVersion]

        var isEmpty: Bool {
            assets.isEmpty
                && accounts.isEmpty
                && institutions.isEmpty
                && reconciliationRecords.isEmpty
                && securitiesReconciliationRecords.isEmpty
                && reconciliationMappingTemplates.isEmpty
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
        if asset.accountID == nil {
            let cadence = snapshot.reviewCadence(for: asset)
            fields += [cadence.rawValue, cadence.displayName]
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
            },
            reconciliationRecords: snapshot.reconciliationHistory.records.filter {
                matches(query: query, reconciliationRecord: $0, in: snapshot)
            },
            securitiesReconciliationRecords:
                snapshot.securitiesReconciliationHistory.records.filter {
                    matches(
                        query: query,
                        securitiesReconciliationRecord: $0,
                        in: snapshot
                    )
                },
            reconciliationMappingTemplates:
                snapshot.reconciliationMappingTemplateHistory.latestVersions.filter {
                    matches(
                        query: normalizedLedgerName(query),
                        fields: [$0.name, $0.sourceLabel ?? ""]
                    )
                }
        )
    }

    static func matches(
        query: String,
        securitiesReconciliationRecord record:
            SecuritiesReconciliationRecord,
        in snapshot: LedgerSnapshot
    ) -> Bool {
        let status = snapshot.reconciliationWorkflowHistory
            .status(for: record.id) ?? record.status
        var fields = [
            status.rawValue,
            status.displayName,
            record.sourceLabel ?? "",
            String(record.invalidRowCount),
            String(record.unresolvedRowCount),
        ]
        for decision in record.decisions {
            fields += [
                decision.snapshot.name,
                decision.snapshot.instrumentIdentifier?.canonical ?? "",
                decision.snapshot.code ?? "",
                decision.snapshot.marketNamespace ?? "",
                decision.snapshot.currency.rawValue,
                NSDecimalNumber(
                    decimal: decision.snapshot.currentValue.amount
                ).stringValue,
                String(
                    format: "%04d-%02d-%02d",
                    decision.snapshot.asOf.year,
                    decision.snapshot.asOf.month,
                    decision.snapshot.asOf.day
                ),
                decision.outcome.rawValue,
                decision.matchRule?.rawValue ?? "",
            ]
        }
        if let account = snapshot.accounts.first(where: {
            $0.id == record.accountID
        }) {
            fields += accountFields(account, in: snapshot)
        }
        fields += snapshot.positionReconciliationAdjustmentHistory
            .positionAdjustments.filter {
                $0.reconciliationRecordID == record.id
            }.flatMap {
                [
                    $0.source ?? "",
                    NSDecimalNumber(
                        decimal: $0.beforeQuantity ?? .zero
                    ).stringValue,
                    NSDecimalNumber(
                        decimal: $0.afterQuantity
                    ).stringValue,
                    NSDecimalNumber(
                        decimal: $0.difference
                    ).stringValue,
                ]
            }
        fields += snapshot.positionReconciliationAdjustmentHistory
            .costBasisAdjustments.filter {
                $0.reconciliationRecordID == record.id
            }.flatMap {
                [
                    $0.source ?? "",
                    $0.kind.rawValue,
                    NSDecimalNumber(
                        decimal: $0.afterCostBasis.amount
                    ).stringValue,
                    $0.afterCostBasis.currency.rawValue,
                ]
            }
        fields += workflowFields(
            recordID: record.id,
            in: snapshot
        )
        return matches(
            query: normalizedLedgerName(query),
            fields: fields
        )
    }

    static func matches(
        query: String,
        reconciliationRecord record: ReconciliationRecord,
        in snapshot: LedgerSnapshot
    ) -> Bool {
        let status = snapshot.reconciliationWorkflowHistory
            .status(for: record.id) ?? record.status
        var fields = [
            String(
                format: "%04d-%02d-%02d",
                record.snapshot.asOf.year,
                record.snapshot.asOf.month,
                record.snapshot.asOf.day
            ),
            record.snapshot.sourceType.rawValue,
            status.rawValue,
            status.displayName,
            record.snapshot.balance.currency.rawValue,
            NSDecimalNumber(decimal: record.snapshot.balance.amount).stringValue,
            record.confirmedChange.asset.name,
            record.importAudit?.sourceLabel ?? "",
            record.importAudit?.sourceValue ?? "",
        ]
        if let account = snapshot.accounts.first(where: { $0.id == record.accountID }) {
            fields += accountFields(account, in: snapshot)
        }
        fields += workflowFields(
            recordID: record.id,
            in: snapshot
        )
        return matches(query: normalizedLedgerName(query), fields: fields)
    }

    static func workflowFields(
        recordID: UUID,
        in snapshot: LedgerSnapshot
    ) -> [String] {
        snapshot.reconciliationWorkflowHistory.events.filter {
            $0.recordID == recordID
        }.flatMap {
            [
                $0.status.rawValue,
                $0.status.displayName,
                $0.targetKind.rawValue,
                $0.targetID.uuidString,
                $0.correctsRecordID?.uuidString ?? "",
                $0.replacementRecordID?.uuidString ?? "",
                ISO8601DateFormatter().string(
                    from: $0.occurredAt
                ),
            ] + $0.blockingScopes.flatMap {
                [
                    $0.kind.rawValue,
                    String($0.itemCount),
                    $0.value.map {
                        NSDecimalNumber(
                            decimal: $0.amount
                        ).stringValue
                    } ?? "",
                    $0.value?.currency.rawValue ?? "",
                ]
            }
        }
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
        let cadence = snapshot.reviewCadence(for: account)
        fields += [cadence.rawValue, cadence.displayName]
        if let institutionID = account.institutionID,
           let institution = snapshot.institutions.first(where: {
               $0.id == institutionID && !$0.isArchived
           }) {
            fields.append(institution.name)
        }
        return fields
    }
}
