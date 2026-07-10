import Foundation
import Observation

public enum AppStoreError: Error, Equatable, Sendable {
    case noSnapshot
    case busy
    case duplicateAsset(UUID)
    case missingAsset(UUID)
    case duplicateLiability(UUID)
    case missingLiability(UUID)
    case invalidPortfolio
    case invalidSnapshot
    case valuationAssetMismatch
    case assetCurrencyChangeRequiresMigration
    case revisionOverflow
    case repository(LedgerRepositoryError)
    case repositoryFailure
}

public enum LoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(AppStoreError)
}

enum AppStoreOperation: Equatable, Sendable {
    case none
    case loading
    case mutating
}

@MainActor
@Observable
public final class AppStore {
    public private(set) var snapshot: LedgerSnapshot?
    public private(set) var loadState: LoadState = .idle
    public private(set) var lastError: AppStoreError?

    @ObservationIgnored private let repository: any LedgerRepository
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored internal private(set) var operation: AppStoreOperation = .none

    internal var isMutating: Bool { operation == .mutating }

    public init(repository: any LedgerRepository, clock: any AppClock = SystemAppClock()) {
        self.repository = repository
        self.clock = clock
    }

    public func load() async {
        guard operation == .none else {
            recordBusy()
            return
        }
        operation = .loading
        defer { operation = .none }
        loadState = .loading
        do {
            snapshot = try await repository.load()
            loadState = .loaded
            lastError = nil
        } catch {
            fail(mapRepositoryError(error, fallback: .loadFailed))
        }
    }

    public func addAsset(_ asset: Asset) async {
        await mutate { current in
            guard !current.portfolio.assets.contains(where: { $0.id == asset.id }) else {
                throw AppStoreError.duplicateAsset(asset.id)
            }
            return try self.replacingPortfolio(
                in: current,
                assets: current.portfolio.assets + [asset]
            )
        }
    }

    public func addAsset(_ asset: Asset, initialValuation: Valuation) async {
        await mutate { current in
            guard initialValuation.assetID == asset.id,
                  initialValuation.value.currency == asset.currency else {
                throw AppStoreError.valuationAssetMismatch
            }
            guard !current.portfolio.assets.contains(where: { $0.id == asset.id }) else {
                throw AppStoreError.duplicateAsset(asset.id)
            }
            return try self.replacingPortfolio(
                in: current,
                assets: current.portfolio.assets + [asset],
                valuations: current.portfolio.valuations + [initialValuation]
            )
        }
    }

    public func updateAsset(_ asset: Asset) async {
        await mutate { current in
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == asset.id }) else {
                throw AppStoreError.missingAsset(asset.id)
            }
            let original = current.portfolio.assets[index]
            if original.currency != asset.currency,
               current.portfolio.valuations.contains(where: { $0.assetID == asset.id }) {
                throw AppStoreError.assetCurrencyChangeRequiresMigration
            }
            var assets = current.portfolio.assets
            assets[index] = asset
            return try self.replacingPortfolio(in: current, assets: assets)
        }
    }

    public func updateAsset(_ asset: Asset, valuation: Valuation) async {
        await mutate { current in
            guard valuation.assetID == asset.id,
                  valuation.value.currency == asset.currency else {
                throw AppStoreError.valuationAssetMismatch
            }
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == asset.id }) else {
                throw AppStoreError.missingAsset(asset.id)
            }
            let original = current.portfolio.assets[index]
            if original.currency != asset.currency,
               current.portfolio.valuations.contains(where: { $0.assetID == asset.id }) {
                throw AppStoreError.assetCurrencyChangeRequiresMigration
            }
            var assets = current.portfolio.assets
            assets[index] = asset
            let valuations = current.portfolio.valuations.filter {
                !($0.assetID == valuation.assetID && $0.asOf == valuation.asOf)
            } + [valuation]
            return try self.replacingPortfolio(
                in: current,
                assets: assets,
                valuations: valuations
            )
        }
    }

    public func archiveAsset(id: UUID) async {
        await mutate { current in
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingAsset(id)
            }
            let asset = current.portfolio.assets[index]
            var assets = current.portfolio.assets
            assets[index] = try Asset(
                id: asset.id,
                name: asset.name,
                category: asset.category,
                market: asset.market,
                currency: asset.currency,
                liquidity: asset.liquidity,
                quantity: asset.quantity,
                costBasis: asset.costBasis,
                isArchived: true
            )
            return try self.replacingPortfolio(in: current, assets: assets)
        }
    }

    public func addLiability(_ liability: Liability) async {
        await mutate { current in
            guard !current.portfolio.liabilities.contains(where: { $0.id == liability.id }) else {
                throw AppStoreError.duplicateLiability(liability.id)
            }
            return try self.replacingPortfolio(
                in: current,
                liabilities: current.portfolio.liabilities + [liability]
            )
        }
    }

    public func updateLiability(_ liability: Liability) async {
        await mutate { current in
            guard let index = current.portfolio.liabilities.firstIndex(where: { $0.id == liability.id }) else {
                throw AppStoreError.missingLiability(liability.id)
            }
            var liabilities = current.portfolio.liabilities
            liabilities[index] = liability
            return try self.replacingPortfolio(in: current, liabilities: liabilities)
        }
    }

    public func archiveLiability(id: UUID) async {
        await mutate { current in
            guard let index = current.portfolio.liabilities.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingLiability(id)
            }
            let liability = current.portfolio.liabilities[index]
            var liabilities = current.portfolio.liabilities
            liabilities[index] = try Liability(
                id: liability.id,
                name: liability.name,
                kind: liability.kind,
                balance: liability.balance,
                annualInterestRate: liability.annualInterestRate,
                monthlyPayment: liability.monthlyPayment,
                dueDate: liability.dueDate,
                isArchived: true
            )
            return try self.replacingPortfolio(in: current, liabilities: liabilities)
        }
    }

    @discardableResult
    public func updateReportingCurrency(_ currency: Currency) async -> Bool {
        guard operation == .none else {
            recordBusy()
            return false
        }
        guard let current = snapshot else {
            fail(.noSnapshot)
            return false
        }
        guard current.reportingCurrency != currency else {
            return true
        }

        return await mutate { current in
            let (nextRevision, overflow) = current.revision.addingReportingOverflow(1)
            guard !overflow else {
                throw AppStoreError.revisionOverflow
            }
            return try LedgerSnapshot(
                portfolio: current.portfolio,
                exchangeRateBook: current.exchangeRateBook,
                reportingCurrency: currency,
                revision: nextRevision,
                updatedAt: max(self.clock.now(), current.updatedAt)
            )
        }
    }

    @discardableResult
    private func mutate(_ build: (LedgerSnapshot) throws -> LedgerSnapshot) async -> Bool {
        guard operation == .none else {
            recordBusy()
            return false
        }
        guard let current = snapshot else {
            fail(.noSnapshot)
            return false
        }

        operation = .mutating
        defer { operation = .none }
        do {
            let proposed = try build(current)
            try await repository.save(proposed, expectedRevision: current.revision)
            snapshot = proposed
            loadState = .loaded
            lastError = nil
            return true
        } catch let error as AppStoreError {
            fail(error)
        } catch is PortfolioError {
            fail(.invalidPortfolio)
        } catch is LedgerSnapshotError {
            fail(.invalidSnapshot)
        } catch {
            fail(mapRepositoryError(error, fallback: .saveFailed))
        }
        return false
    }

    private func replacingPortfolio(
        in current: LedgerSnapshot,
        assets: [Asset]? = nil,
        liabilities: [Liability]? = nil,
        valuations: [Valuation]? = nil
    ) throws -> LedgerSnapshot {
        let portfolio = try Portfolio(
            assets: assets ?? current.portfolio.assets,
            liabilities: liabilities ?? current.portfolio.liabilities,
            valuations: valuations ?? current.portfolio.valuations
        )
        let (nextRevision, overflow) = current.revision.addingReportingOverflow(1)
        guard !overflow else {
            throw AppStoreError.revisionOverflow
        }
        return try LedgerSnapshot(
            portfolio: portfolio,
            exchangeRateBook: current.exchangeRateBook,
            reportingCurrency: current.reportingCurrency,
            revision: nextRevision,
            updatedAt: max(clock.now(), current.updatedAt)
        )
    }

    private func mapRepositoryError(
        _ error: any Error,
        fallback: LedgerRepositoryError
    ) -> AppStoreError {
        if let repositoryError = error as? LedgerRepositoryError {
            return .repository(repositoryError)
        }
        return .repository(fallback)
    }

    private func fail(_ error: AppStoreError) {
        lastError = error
        loadState = .failed(error)
    }

    private func recordBusy() {
        lastError = .busy
    }
}
