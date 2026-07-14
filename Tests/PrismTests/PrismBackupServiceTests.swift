import Foundation
import Testing
@testable import Prism

@Suite("Encrypted Prism ledger backup")
struct PrismBackupServiceTests {
    private let passphrase = "correct horse battery staple"

    @Test("Round-trips complete Advisor Report History without credentials or scheduler state")
    func advisorHistoryRoundTrip() throws {
        let generatedAt = Date(timeIntervalSince1970: 1_783_987_200)
        let fixture = try latestAdvisorFixture(generatedAt: generatedAt)
        let report = try AdvisorReportHistoryRecord(
            id: UUID(uuidString: "d4000000-0000-0000-0000-000000000001")!,
            origin: .automatic,
            report: fixture.1,
            input: fixture.0
        )
        let service = PrismBackupService(iterations: 100_000)

        let data = try service.seal(
            snapshot: makeSnapshot(),
            advisorReportHistory: [report],
            passphrase: passphrase,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let payload = try service.open(data, passphrase: passphrase)

        #expect(payload.version == 2)
        #expect(payload.advisorReportHistory == [report])
        let encryptedText = String(decoding: data, as: UTF8.self)
        #expect(!encryptedText.localizedCaseInsensitiveContains("apiKey"))
        #expect(!encryptedText.contains("automaticAnalysisAuthorization"))
        #expect(!encryptedText.contains("dailyExecution"))
        #expect(!encryptedText.contains(report.id))
    }

    @Test("Round-trips a complete validated ledger snapshot")
    @MainActor
    func roundTrip() async throws {
        let snapshot = try makeSnapshot()
        let exportedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let service = PrismBackupService(iterations: 100_000)

        let data = try service.seal(
            snapshot: snapshot,
            passphrase: passphrase,
            exportedAt: exportedAt
        )
        let payload = try service.open(data, passphrase: passphrase)

        #expect(payload.version == 1)
        #expect(payload.exportedAt == exportedAt)
        #expect(payload.snapshot == snapshot)
        #expect(payload.snapshot.institutions.first?.name == "招商银行")
        #expect(payload.snapshot.accounts.count == 2)
        #expect(payload.snapshot.portfolio.assets.first?.accountID
            == payload.snapshot.accounts.first?.id)
        #expect(payload.snapshot.transfers.count == 2)
        #expect(payload.snapshot.transfers.count { $0.isVoided } == 1)
        let openedValuation = try #require(payload.snapshot.portfolio.valuations.first)
        #expect(openedValuation.method == .appraisal)
        #expect(openedValuation.source == "独立评估机构")
        #expect(openedValuation.note == "现场复核：保守采用快速变现口径")

        let repository = InMemoryLedgerRepository(snapshot: try emptySnapshot())
        let store = AppStore(repository: repository)
        await store.load()
        #expect(await store.restoreLedger(from: payload.snapshot))
        let restoredValuation = try #require(store.snapshot?.portfolio.valuations.first)
        #expect(restoredValuation.method == .appraisal)
        #expect(restoredValuation.source == "独立评估机构")
        #expect(restoredValuation.note == "现场复核：保守采用快速变现口径")
        #expect(store.snapshot?.institutions == snapshot.institutions)
        #expect(store.snapshot?.accounts == snapshot.accounts)
        #expect(store.snapshot?.transfers == snapshot.transfers)
        #expect(store.snapshot?.portfolio.assets.first?.accountID
            == snapshot.portfolio.assets.first?.accountID)
        #expect(!data.contains(Data("现场复核：保守采用快速变现口径".utf8)))
        #expect(!data.contains(Data("应急储备".utf8)))
        #expect(!data.contains(Data("房屋贷款".utf8)))
        #expect(!data.contains(Data("应急金目标".utf8)))
        #expect(!data.contains(Data("800000".utf8)))
        #expect(!data.contains(Data("招商银行".utf8)))
        #expect(!data.contains(Data("应急储备账户".utf8)))
        #expect(!data.contains(Data("\"portfolio\"".utf8)))
        #expect(!data.contains(Data(passphrase.utf8)))
    }

    @Test("Wrong passphrase and ciphertext tampering fail authentication")
    func authenticationFailure() throws {
        let service = PrismBackupService(iterations: 100_000)
        let data = try service.seal(
            snapshot: makeSnapshot(),
            passphrase: passphrase,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        #expect(throws: PrismBackupError.authenticationFailed) {
            try service.open(data, passphrase: "wrong password value")
        }

        let tampered = try mutatingEnvelope(data) { object in
            let encoded = try #require(object["sealedPayload"] as? String)
            var sealed = try #require(Data(base64Encoded: encoded))
            sealed[sealed.index(before: sealed.endIndex)] ^= 0x01
            object["sealedPayload"] = sealed.base64EncodedString()
        }
        #expect(throws: PrismBackupError.authenticationFailed) {
            try service.open(tampered, passphrase: passphrase)
        }
        #expect(!String(describing: PrismBackupError.authenticationFailed).contains(passphrase))
    }

    @Test("Authenticated format header rejects downgrade and malformed parameters")
    func headerValidation() throws {
        let service = PrismBackupService(iterations: 100_000)
        let data = try service.seal(
            snapshot: makeSnapshot(),
            passphrase: passphrase,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        for field in ["magic", "kdf"] {
            let changed = try mutatingEnvelope(data) { $0[field] = "unsupported" }
            #expect(throws: PrismBackupError.unsupportedFormat) {
                try service.open(changed, passphrase: passphrase)
            }
        }
        let changedVersion = try mutatingEnvelope(data) { $0["version"] = 2 }
        #expect(throws: PrismBackupError.unsupportedFormat) {
            try service.open(changedVersion, passphrase: passphrase)
        }
        let weakIterations = try mutatingEnvelope(data) { $0["iterations"] = 99_999 }
        #expect(throws: PrismBackupError.invalidEnvelope) {
            try service.open(weakIterations, passphrase: passphrase)
        }
        let shortSalt = try mutatingEnvelope(data) {
            $0["salt"] = Data(repeating: 0x01, count: 15).base64EncodedString()
        }
        #expect(throws: PrismBackupError.invalidEnvelope) {
            try service.open(shortSalt, passphrase: passphrase)
        }
        let changedIterations = try mutatingEnvelope(data) { $0["iterations"] = 100_001 }
        #expect(throws: PrismBackupError.authenticationFailed) {
            try service.open(changedIterations, passphrase: passphrase)
        }
        let changedSalt = try mutatingEnvelope(data) {
            $0["salt"] = Data(repeating: 0x02, count: 16).base64EncodedString()
        }
        #expect(throws: PrismBackupError.authenticationFailed) {
            try service.open(changedSalt, passphrase: passphrase)
        }
        let excessiveIterations = try mutatingEnvelope(data) { $0["iterations"] = 2_000_001 }
        #expect(throws: PrismBackupError.invalidEnvelope) {
            try service.open(excessiveIterations, passphrase: passphrase)
        }
        #expect(throws: PrismBackupError.invalidEnvelope) {
            try service.open(Data("not-json".utf8), passphrase: passphrase)
        }
    }

    @Test("Passphrase and input bounds fail before cryptographic work")
    func bounds() throws {
        let service = PrismBackupService(
            iterations: 100_000,
            maximumBackupBytes: 512
        )
        let snapshot = try makeSnapshot()

        #expect(throws: PrismBackupError.invalidPassphrase) {
            try service.seal(snapshot: snapshot, passphrase: "too short")
        }
        #expect(throws: PrismBackupError.invalidPassphrase) {
            try service.seal(
                snapshot: snapshot,
                passphrase: String(repeating: "x", count: 1_025)
            )
        }
        #expect(throws: PrismBackupError.payloadTooLarge) {
            try service.open(Data(repeating: 0, count: 513), passphrase: passphrase)
        }
        #expect(throws: PrismBackupError.payloadTooLarge) {
            try service.seal(snapshot: snapshot, passphrase: passphrase)
        }
    }

    @Test("Production envelope bound covers every legal history record")
    func completeHistoryCapacityBound() {
        let legalPlaintextBytes =
            EncryptedAdvisorReportHistoryRepository.maximumReports
            * EncryptedAdvisorReportHistoryRepository.defaultMaximumRecordBytes
            + EncryptedSQLiteLedgerRepository.defaultMaximumCiphertextBytes
        let base64EnvelopeBytes = legalPlaintextBytes * 4 / 3
            + 16 * 1_024 * 1_024

        #expect(PrismBackupService.maximumSupportedBytes > base64EnvelopeBytes)
    }

    @Test("Production key derivation stays responsive on the reference Mac", .timeLimit(.minutes(1)))
    func productionPerformance() throws {
        let service = PrismBackupService()
        let snapshot = try makeSnapshot()
        let clock = ContinuousClock()

        let sealStart = clock.now
        let data = try service.seal(snapshot: snapshot, passphrase: passphrase)
        let sealDuration = sealStart.duration(to: clock.now)
        let openStart = clock.now
        let payload = try service.open(data, passphrase: passphrase)
        let openDuration = openStart.duration(to: clock.now)

        #expect(payload.snapshot == snapshot)
        if PerformanceAssertionGate.isEnabled {
            #expect(sealDuration < .seconds(2))
            #expect(openDuration < .seconds(2))
        }
        print(
            "PRISM_BACKUP_BENCHMARK seal_ms=\(milliseconds(sealDuration)) "
                + "open_ms=\(milliseconds(openDuration)) bytes=\(data.count)"
        )
    }

    @Test("Concurrent exports use unique salts and all reopen", .timeLimit(.minutes(1)))
    func concurrentExportsAreUnique() async throws {
        let service = PrismBackupService()
        let snapshot = try makeSnapshot()

        let outputs = try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    try service.seal(snapshot: snapshot, passphrase: passphrase)
                }
            }
            var values: [Data] = []
            for try await value in group { values.append(value) }
            return values
        }

        #expect(outputs.count == 10)
        #expect(Set(outputs).count == 10)
        for data in outputs {
            #expect(try service.open(data, passphrase: passphrase).snapshot == snapshot)
        }
    }

    private func mutatingEnvelope(
        _ data: Data,
        mutation: (inout [String: Any]) throws -> Void
    ) throws -> Data {
        var object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        try mutation(&object)
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000
            + Double(components.attoseconds) / 1_000_000_000_000_000
    }

    private func makeSnapshot() throws -> LedgerSnapshot {
        let institution = try Institution(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000001")!,
            name: "招商银行"
        )
        let sourceAccount = try Account(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000002")!,
            name: "应急储备账户",
            institutionID: institution.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .emergencyReserve,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: Money(60_000, currency: .cny)
        )
        let destinationAccount = try Account(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000003")!,
            name: "投资账户",
            institutionID: institution.id,
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional
        )
        let assetID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let asset = try Asset(
            id: assetID,
            name: "应急储备",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            costBasis: Money(20_000, currency: .cny),
            accountID: sourceAccount.id
        )
        let valuation = try Valuation(
            assetID: assetID,
            value: Money(20_500, currency: .cny),
            asOf: Date(timeIntervalSince1970: 1_700_000_000),
            source: "独立评估机构",
            method: .appraisal,
            note: "现场复核：保守采用快速变现口径"
        )
        let liability = try Liability(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000002")!,
            name: "房屋贷款",
            kind: .mortgage,
            balance: Money(800_000, currency: .cny),
            annualInterestRate: Decimal(string: "0.0325")!,
            monthlyPayment: Money(5_000, currency: .cny)
        )
        let transaction = try PositionTransaction(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000003")!,
            assetID: assetID,
            tradeDate: FinancialDate(year: 2023, month: 11, day: 14),
            sameDayOrder: 0,
            kind: .fee(amount: Money(10, currency: .cny))
        )
        let goal = try FinancialGoal(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000004")!,
            name: "应急金目标",
            kind: .emergencyFund,
            targetAmount: Money(60_000, currency: .cny),
            preparedAmount: Money(20_500, currency: .cny),
            targetDate: FinancialDate(year: 2027, month: 12, day: 31),
            priority: .high,
            acceptableDelayDays: 30
        )
        let analysisInputState = try AnalysisInputState(
            transactions: [transaction],
            completeTransactionHistoryAssetIDs: [assetID],
            goals: [goal]
        )
        let transfers = [
            try Transfer(
                id: UUID(uuidString: "50000000-0000-0000-0000-000000000004")!,
                date: FinancialDate(year: 2026, month: 7, day: 14),
                sourceAccountID: sourceAccount.id,
                destinationAccountID: destinationAccount.id,
                sentAmount: Money(700, currency: .cny),
                receivedAmount: Money(100, currency: .usd)
            ),
            try Transfer(
                id: UUID(uuidString: "50000000-0000-0000-0000-000000000005")!,
                date: FinancialDate(year: 2026, month: 7, day: 13),
                sourceAccountID: destinationAccount.id,
                destinationAccountID: sourceAccount.id,
                sentAmount: Money(10, currency: .usd),
                receivedAmount: Money(70, currency: .cny),
                isVoided: true
            ),
        ]
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                liabilities: [liability],
                valuations: [valuation]
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            reportingCurrency: .cny,
            analysisInputState: analysisInputState,
            institutions: [institution],
            accounts: [sourceAccount, destinationAccount],
            transfers: transfers,
            revision: 7,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func emptySnapshot() throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_600_000_000)
            ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: Date(timeIntervalSince1970: 1_600_000_000)
        )
    }
}
