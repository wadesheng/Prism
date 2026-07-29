import Foundation
import Testing
@testable import Prism

@Suite("Anonymous Account advisor evidence")
struct AdvisorAccountEvidenceTests {
    private let generatedAt = Date(timeIntervalSince1970: 1_768_435_200)

    @Test("Default builder sends only the Account allowlist and opaque evidence IDs")
    func allowlistedInputIsAnonymous() throws {
        let fixture = try accountLedger()

        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: fixture.ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let metrics = Dictionary(uniqueKeysWithValues: input.metrics.map { ($0.id, $0) })

        #expect(metrics["account.active.count"]?.value == "2")
        #expect(metrics["institution.active.count"]?.value == "1")
        #expect(metrics["account.empty.count"]?.value == "0")
        #expect(metrics["account.unassignedAsset.share"]?.value == "0.1")
        #expect(metrics["account.type.bank.share"]?.value == "0.7")
        #expect(metrics["account.type.securities.share"]?.value == "0.2")
        #expect(metrics["account.purpose.dailySpending.share"]?.value == "0.7")
        #expect(metrics["account.purpose.investment.share"]?.value == "0.2")
        #expect(metrics["account.cashAboveTarget.count"]?.value == "1")
        #expect(metrics["account.cashAboveTarget.amount"]?.value == "200")
        #expect(metrics["account.gap.cashAboveTargetEvaluation.count"]?.value == "0")
        #expect(metrics["account.coverage.valuation.share"]?.value == "1")
        #expect(metrics["account.coverage.exchangeRate.share"]?.value == "1")
        #expect(metrics["account.gap.missingValuation.count"]?.value == "0")
        #expect(metrics["account.gap.missingExchangeRate.count"]?.value == "0")
        #expect(metrics["account.possibleDuplicatePair.count"] == nil)

        let accountEvidenceID = try #require(metrics.keys.first {
            $0.hasPrefix("account.maximum.evidence:")
        })
        let institutionEvidenceID = try #require(metrics.keys.first {
            $0.hasPrefix("institution.maximum.evidence:")
        })
        #expect(metrics[accountEvidenceID]?.value == "0.7")
        #expect(metrics[institutionEvidenceID]?.value == "0.7")
        #expect(!accountEvidenceID.contains(fixture.primaryAccountID.uuidString.lowercased()))
        #expect(!institutionEvidenceID.contains(fixture.institutionID.uuidString.lowercased()))

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let json = try #require(String(data: encoder.encode(input), encoding: .utf8)).lowercased()
        for forbidden in fixture.forbiddenCloudValues {
            #expect(!json.contains(forbidden.lowercased()))
        }
        #expect(!json.contains("sourceaccountid"))
        #expect(!json.contains("destinationaccountid"))
        #expect(!json.contains("sentamount"))
        #expect(!json.contains("receivedamount"))

        let request = try OpenAIAdvisorRequestFactory().make(
            input: input,
            apiKey: "test-key"
        )
        let requestBody = String(decoding: try #require(request.httpBody), as: UTF8.self)
            .lowercased()
        for forbidden in fixture.forbiddenCloudValues {
            #expect(!requestBody.contains(forbidden.lowercased()))
        }
        #expect(!requestBody.contains("sourceaccountid"))
        #expect(!requestBody.contains("destinationaccountid"))
        #expect(!requestBody.contains("sentamount"))
        #expect(!requestBody.contains("receivedamount"))
    }

    @Test("Candidate can cite only Account evidence IDs present in this input")
    func candidateAccountEvidenceIsInputBound() throws {
        let fixture = try accountLedger()
        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: fixture.ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let evidenceID = try #require(input.metrics.map(\.id).first {
            $0.hasPrefix("account.maximum.evidence:")
        })

        let candidate = try accountCandidate(evidenceID: evidenceID, input: input)
        _ = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)

        let forgedID = "account.maximum.evidence:\(String(repeating: "f", count: 64))"
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: accountCandidate(evidenceID: forgedID, input: input),
                against: input
            )
        }
    }

    @Test("Verified report renders and persists generation-time Account labels locally")
    func reportLabelSnapshotIsLocalAndImmutable() throws {
        let fixture = try accountLedger()
        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: fixture.ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let evidenceIDs = input.metrics.map(\.id).filter {
            $0.hasPrefix("account.maximum.evidence:")
                || $0.hasPrefix("institution.maximum.evidence:")
        }.sorted()
        #expect(evidenceIDs.count == 2)
        let candidate = try accountCandidate(evidenceIDs: evidenceIDs, input: input)
        let guarded = try AdvisorCandidateValidator().validate(
            candidate: candidate,
            against: input
        )
        let labelSnapshot = try AdvisorReportLabelSnapshot(
            ledger: fixture.ledger,
            candidate: candidate
        )
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses",
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )

        let report = try AdvisorReport.finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: labelSnapshot
        )

        #expect(report.labelSnapshot.availability == .available)
        #expect(report.labelSnapshot.entries.count == 2)
        #expect(report.labelSnapshot.entries.contains {
            $0.accountName == "工资私密账户" && $0.institutionName == "招商秘密银行"
        })
        #expect(report.labelSnapshot.entries.contains {
            $0.accountName == nil && $0.institutionName == "招商秘密银行"
        })
        #expect(report.support[0].text.contains("工资私密账户"))
        #expect(report.support[0].text.contains("招商秘密银行"))

        let encodedReport = try JSONEncoder().encode(report)
        try AdvisorReport.validatePersistenceIntegrity(
            from: encodedReport,
            sourceLedgerRevision: report.sourceLedgerRevision,
            formulaVersion: report.catalog.formulaVersion,
            generatedAt: report.audit.generatedAt,
            inputDigest: report.audit.inputDigest,
            rendererVersion: report.rendererVersion,
            audit: report.audit
        )
        #expect(try AdvisorReport.decode(
            from: encodedReport,
            against: input,
            audit: audit
        ) == report)
        var tampered = try #require(
            JSONSerialization.jsonObject(with: encodedReport) as? [String: Any]
        )
        var tamperedSnapshot = try #require(
            tampered["labelSnapshot"] as? [String: Any]
        )
        var tamperedEntries = try #require(
            tamperedSnapshot["entries"] as? [[String: Any]]
        )
        tamperedEntries.removeLast()
        tamperedSnapshot["entries"] = tamperedEntries
        tampered["labelSnapshot"] = tamperedSnapshot
        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.decode(
                from: JSONSerialization.data(withJSONObject: tampered, options: [.sortedKeys]),
                against: input,
                audit: audit
            )
        }
        let restored = try StoredLatestAdvisorReport(report: report).restore(against: input)
        #expect(restored == report)
        #expect(restored.labelSnapshot.entries.map(\.accountName).contains("工资私密账户"))

        let renamedLedger = try renamedAccountLedger(from: fixture.ledger)
        let currentLabels = try AdvisorReportLabelSnapshot(
            ledger: renamedLedger,
            candidate: candidate
        )
        #expect(currentLabels.entries.contains {
            $0.accountName == "已改名工资账户" && $0.institutionName == "已改名机构"
        })
        #expect(currentLabels.entries.contains {
            $0.accountName == nil && $0.institutionName == "已改名机构"
        })
        #expect(report.support[0].text.contains("工资私密账户"))
        #expect(!report.support[0].text.contains("已改名工资账户"))
        #expect(report.labelSnapshot.entries.map(\.institutionName).contains("招商秘密银行"))
        #expect(!report.labelSnapshot.entries.map(\.institutionName).contains("已改名机构"))
    }

    @Test("Legacy reports without a label snapshot remain readable")
    func legacyReportWithoutLabelSnapshot() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let report = try finalizedReport(ledger: ledger)
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]
        )
        object.removeValue(forKey: "labelSnapshot")

        let restored = try AdvisorReport.decode(
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            against: input,
            audit: report.audit
        )

        #expect(restored.labelSnapshot == .notRecorded)
        #expect(restored.conclusion == report.conclusion)
    }

    @Test("Local report explicitly degrades without Account data or complete coverage")
    func localDegradationPresentation() throws {
        let noAccountReport = try finalizedReport(
            ledger: PreviewData.sampleSnapshot()
        )
        let noAccount = AdvisorReportPresentation(report: noAccountReport)
        #expect(noAccountReport.labelSnapshot.availability == .noAccountData)
        #expect(noAccount.accountEvidenceText.contains("没有活跃账户"))
        #expect(noAccount.accountEvidenceText.contains("未生成账户集中度洞察"))

        let incompleteLedger = try accountLedger(missingSecondaryValuation: true).ledger
        let incompleteReport = try finalizedReport(ledger: incompleteLedger)
        let incomplete = AdvisorReportPresentation(report: incompleteReport)
        #expect(incompleteReport.labelSnapshot.availability == .insufficientCoverage)
        #expect(incomplete.accountEvidenceText.contains("估值或汇率覆盖不足"))
        #expect(incomplete.accountEvidenceText.contains("不推断完整账户集中度"))
    }

    @Test("Cash Above Target is omitted without policy or complete cash evidence")
    func cashTargetRequiresPolicyAndEvidence() throws {
        let withoutPolicy = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: accountLedger(targetConfigured: false).ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        #expect(!withoutPolicy.metrics.contains {
            $0.id.hasPrefix("account.cashAboveTarget.")
                || $0.id.hasPrefix("account.gap.cashAboveTarget")
        })

        let incomplete = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: accountLedger(missingPrimaryCashValuation: true).ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let metrics = Dictionary(uniqueKeysWithValues: incomplete.metrics.map { ($0.id, $0) })
        #expect(metrics["account.gap.cashAboveTargetEvaluation.count"]?.value == "1")
        #expect(metrics["account.cashAboveTarget.count"] == nil)
        #expect(metrics["account.cashAboveTarget.amount"] == nil)

        let currencyGapLedger = try cashTargetCurrencyGapLedger()
        let currencyGapInput = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: currencyGapLedger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        #expect(currencyGapInput.metrics.contains {
            $0.id == "account.gap.cashAboveTargetEvaluation.count" && $0.value == "1"
        })
        let currencyGapReport = try finalizedReport(ledger: currencyGapLedger)
        #expect(currencyGapReport.labelSnapshot.availability == .insufficientCoverage)
        #expect(
            AdvisorReportPresentation(report: currencyGapReport)
                .accountEvidenceText.contains("估值或汇率覆盖不足")
        )

        let aggregateGapLedger = try cashTargetAggregateCurrencyGapLedger()
        let aggregateGapInput = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: aggregateGapLedger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        #expect(aggregateGapInput.metrics.contains {
            $0.id == "account.gap.cashAboveTargetExchangeRate.count" && $0.value == "1"
        })
        #expect(!aggregateGapInput.metrics.contains {
            $0.id == "account.cashAboveTarget.amount"
        })
        let aggregateGapReport = try finalizedReport(ledger: aggregateGapLedger)
        #expect(aggregateGapReport.labelSnapshot.availability == .insufficientCoverage)
        #expect(
            AdvisorReportPresentation(report: aggregateGapReport)
                .accountEvidenceText.contains("估值或汇率覆盖不足")
        )
    }

    private func finalizedReport(ledger: LedgerSnapshot) throws -> AdvisorReport {
        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let candidate = try DeepSeekAdvisorRequestFactory()
            .locallyValidatedFallback(for: input)
        let guarded = try AdvisorCandidateValidator().validate(
            candidate: candidate,
            against: input
        )
        return try AdvisorReport.finalize(
            guarded: guarded,
            audit: AdvisorAuditMetadata(
                providerID: "openai.responses",
                requestModelID: OpenAIAdvisorConfiguration.requestModelID,
                responseModelID: OpenAIAdvisorConfiguration.requestModelID,
                promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
                generatedAt: generatedAt,
                validationStatus: .validated,
                inputDigest: input.canonicalDigest
            ),
            labelSnapshot: AdvisorReportLabelSnapshot(
                ledger: ledger,
                candidate: candidate
            )
        )
    }

    private func accountCandidate(
        evidenceID: String,
        input: AdvisorAnalysisInput
    ) throws -> AdvisorReportCandidate {
        try accountCandidate(evidenceIDs: [evidenceID], input: input)
    }

    private func accountCandidate(
        evidenceIDs: [String],
        input: AdvisorAnalysisInput
    ) throws -> AdvisorReportCandidate {
        let statement: [String: Any] = [
            "templateID": "accountFact",
            "metricIDs": evidenceIDs.sorted(),
            "allocationIDs": [],
            "goalIDs": [],
            "officialNewsItemIDs": [],
        ]
        let fallback = try DeepSeekAdvisorRequestFactory()
            .locallyValidatedFallback(for: input)
        var object = candidateObject(fallback)
        object["support"] = fallback.support
            .filter { $0.templateID != .accountFact }
            .map(statementObject) + [statement]
        return try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func candidateObject(
        _ candidate: AdvisorReportCandidate
    ) -> [String: Any] {
        [
            "schemaVersion": candidate.schemaVersion,
            "conclusion": statementObject(candidate.conclusion),
            "support": candidate.support.map(statementObject),
            "counterevidence": candidate.counterevidence.map(statementObject),
            "advantages": candidate.advantages.map(statementObject),
            "risks": candidate.risks.map(statementObject),
            "dataGaps": candidate.dataGaps.map(statementObject),
            "scenarios": candidate.scenarios.map {
                [
                    "templateID": $0.templateID.rawValue,
                    "scenarioKind": $0.scenarioKind.rawValue,
                    "metricIDs": $0.metricIDs,
                    "allocationIDs": $0.allocationIDs,
                    "goalIDs": $0.goalIDs,
                    "officialNewsItemIDs": $0.officialNewsItemIDs,
                ]
            },
            "plans": candidate.plans.map {
                [
                    "templateID": $0.templateID.rawValue,
                    "proposalTaskID": $0.proposalTaskID,
                    "metricIDs": $0.metricIDs,
                    "allocationIDs": $0.allocationIDs,
                    "goalIDs": $0.goalIDs,
                    "officialNewsItemIDs": $0.officialNewsItemIDs,
                ]
            },
            "triggers": candidate.triggers.map(statementObject),
            "reviewConditions": candidate.reviewConditions.map(statementObject),
            "confidence": candidate.confidence,
        ]
    }

    private func statementObject(
        _ statement: AdvisorStatementCandidate
    ) -> [String: Any] {
        [
            "templateID": statement.templateID.rawValue,
            "metricIDs": statement.metricIDs,
            "allocationIDs": statement.allocationIDs,
            "goalIDs": statement.goalIDs,
            "officialNewsItemIDs": statement.officialNewsItemIDs,
        ]
    }

    private func accountLedger(
        missingSecondaryValuation: Bool = false,
        targetConfigured: Bool = true,
        missingPrimaryCashValuation: Bool = false
    ) throws -> (
        ledger: LedgerSnapshot,
        primaryAccountID: UUID,
        institutionID: UUID,
        forbiddenCloudValues: [String]
    ) {
        let institutionID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let primaryAccountID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        let secondaryAccountID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
        let transferID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
        let institution = try Institution(id: institutionID, name: "招商秘密银行")
        let primary = try Account(
            id: primaryAccountID,
            name: "工资私密账户",
            institutionID: institutionID,
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: targetConfigured ? try Money(500, currency: .cny) : nil
        )
        let secondary = try Account(
            id: secondaryAccountID,
            name: "投资私密账户",
            type: .securities,
            baseCurrency: .cny,
            purpose: .investment,
            accessibility: .conditional
        )
        let primaryCash = try Asset(
            name: "账户现金秘密资产",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: primaryAccountID
        )
        let secondaryFund = try Asset(
            name: "账户基金秘密资产",
            category: .fund,
            market: .notApplicable,
            currency: .cny,
            liquidity: .medium,
            accountID: secondaryAccountID
        )
        let unassignedCash = try Asset(
            name: "未归属秘密资产",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let asOf = Date(timeIntervalSince1970: 1_768_348_800)
        var valuations = try [
            Valuation(assetID: primaryCash.id, value: Money(700, currency: .cny), asOf: asOf, source: "manual", method: .manual),
            Valuation(assetID: secondaryFund.id, value: Money(200, currency: .cny), asOf: asOf, source: "manual", method: .manual),
            Valuation(assetID: unassignedCash.id, value: Money(100, currency: .cny), asOf: asOf, source: "manual", method: .manual),
        ]
        if missingSecondaryValuation {
            valuations.removeAll { $0.assetID == secondaryFund.id }
        }
        if missingPrimaryCashValuation {
            valuations.removeAll { $0.assetID == primaryCash.id }
        }
        let transfer = try Transfer(
            id: transferID,
            date: FinancialDate(year: 2026, month: 1, day: 12),
            sourceAccountID: primaryAccountID,
            destinationAccountID: secondaryAccountID,
            sentAmount: Money(777.77, currency: .cny),
            receivedAmount: Money(777.77, currency: .cny)
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [primaryCash, secondaryFund, unassignedCash],
                valuations: valuations
            ),
            exchangeRateBook: try ExchangeRateBook(rates: [], snapshotDate: asOf),
            reportingCurrency: .cny,
            institutions: [institution],
            accounts: [primary, secondary],
            transfers: [transfer],
            revision: 13,
            updatedAt: asOf
        )
        return (
            ledger,
            primaryAccountID,
            institutionID,
            [
                institution.name,
                primary.name,
                secondary.name,
                primaryCash.name,
                secondaryFund.name,
                unassignedCash.name,
                institutionID.uuidString,
                primaryAccountID.uuidString,
                secondaryAccountID.uuidString,
                transferID.uuidString,
                "777.77",
            ]
        )
    }

    private func renamedAccountLedger(from ledger: LedgerSnapshot) throws -> LedgerSnapshot {
        let institutionID = try #require(ledger.institutions.first?.id)
        let institutions = try ledger.institutions.map {
            try Institution(id: $0.id, name: "已改名机构", isArchived: $0.isArchived)
        }
        let accounts = try ledger.accounts.map { account in
            try Account(
                id: account.id,
                name: account.id == ledger.accounts.first?.id
                    ? "已改名工资账户"
                    : "已改名投资账户",
                institutionID: account.institutionID == institutionID ? institutionID : nil,
                type: account.type,
                baseCurrency: account.baseCurrency,
                purpose: account.purpose,
                accessibility: account.accessibility,
                targetCashCeiling: account.targetCashCeiling,
                isArchived: account.isArchived
            )
        }
        return try LedgerSnapshot(
            portfolio: ledger.portfolio,
            exchangeRateBook: ledger.exchangeRateBook,
            reportingCurrency: ledger.reportingCurrency,
            institutions: institutions,
            accounts: accounts,
            transfers: ledger.transfers,
            revision: ledger.revision + 1,
            updatedAt: ledger.updatedAt.addingTimeInterval(60)
        )
    }

    private func cashTargetCurrencyGapLedger() throws -> LedgerSnapshot {
        let asOf = Date(timeIntervalSince1970: 1_768_348_800)
        let account = try Account(
            name: "美元现金目标账户",
            type: .bank,
            baseCurrency: .usd,
            purpose: .emergencyReserve,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: Money(100, currency: .usd)
        )
        let cash = try Asset(
            name: "人民币现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: account.id
        )
        let valuation = try Valuation(
            assetID: cash.id,
            value: Money(700, currency: .cny),
            asOf: asOf,
            source: "manual",
            method: .manual
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(assets: [cash], valuations: [valuation]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: asOf),
            reportingCurrency: .cny,
            accounts: [account],
            revision: 14,
            updatedAt: asOf
        )
    }

    private func cashTargetAggregateCurrencyGapLedger() throws -> LedgerSnapshot {
        let asOf = Date(timeIntervalSince1970: 1_768_348_800)
        let account = try Account(
            name: "美元聚合换汇缺口账户",
            type: .bank,
            baseCurrency: .usd,
            purpose: .emergencyReserve,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: Money(50, currency: .usd)
        )
        let cash = try Asset(
            name: "港币现金",
            category: .cash,
            market: .notApplicable,
            currency: .hkd,
            liquidity: .high,
            accountID: account.id
        )
        let valuation = try Valuation(
            assetID: cash.id,
            value: Money(1_000, currency: .hkd),
            asOf: asOf,
            source: "manual",
            method: .manual
        )
        let hkdToUSD = try #require(Decimal(string: "0.13"))
        let hkdToCNY = try #require(Decimal(string: "0.9"))
        let rates = try [
            ExchangeRate(
                base: .hkd,
                quote: .usd,
                rate: hkdToUSD,
                asOf: asOf,
                source: "manual"
            ),
            ExchangeRate(
                base: .hkd,
                quote: .cny,
                rate: hkdToCNY,
                asOf: asOf,
                source: "manual"
            ),
        ]
        return try LedgerSnapshot(
            portfolio: Portfolio(assets: [cash], valuations: [valuation]),
            exchangeRateBook: ExchangeRateBook(rates: rates, snapshotDate: asOf),
            reportingCurrency: .cny,
            accounts: [account],
            revision: 15,
            updatedAt: asOf
        )
    }
}
