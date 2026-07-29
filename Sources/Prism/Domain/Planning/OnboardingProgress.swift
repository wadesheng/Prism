import Foundation

public enum OnboardingPath:
    String,
    Codable,
    CaseIterable,
    Sendable
{
    case manual
    case importSnapshot
}

public enum OnboardingEntryKind:
    String,
    Codable,
    CaseIterable,
    Sendable
{
    case asset
    case liability
}

public struct OnboardingManualDraft:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public var entryKind:
        OnboardingEntryKind = .asset
    public var name = ""
    public var assetCategory:
        AssetCategory = .cash
    public var liabilityKind:
        LiabilityKind = .creditCard
    public var amount = ""
    public var currency: Currency = .cny
    public var valuationDate = Date()

    public init() {}

    public func buildAssetEntry()
        throws -> OnboardingAssetEntry
    {
        let amount = try parsedAmount()
        let asset = try Asset(
            name: name,
            category: assetCategory,
            market: .notApplicable,
            currency: currency,
            liquidity:
                assetCategory == .cash
                    || assetCategory == .deposit
                    ? .high : .medium
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(
                amount,
                currency: currency
            ),
            asOf: valuationDate,
            source: "首次手工录入",
            method: .manual
        )
        return OnboardingAssetEntry(
            asset: asset,
            valuation: valuation
        )
    }

    public func buildLiability() throws
        -> Liability
    {
        try Liability(
            name: name,
            kind: liabilityKind,
            balance: Money(
                parsedAmount(),
                currency: currency
            ),
            annualInterestRate: .zero
        )
    }

    private func parsedAmount() throws -> Decimal {
        let trimmedName = name.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmedName.isEmpty else {
            throw OnboardingManualDraftError
                .missingName
        }
        let normalized = amount
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            .replacingOccurrences(
                of: ",",
                with: ""
            )
        guard let value = Decimal(
            string: normalized,
            locale: Locale(
                identifier: "en_US_POSIX"
            )
        ),
              !value.isNaN,
              value >= .zero else {
            throw OnboardingManualDraftError
                .invalidAmount
        }
        return value
    }
}

public enum OnboardingManualDraftError:
    Error,
    Equatable,
    Sendable
{
    case missingName
    case invalidAmount
}

public struct OnboardingAssetEntry:
    Equatable,
    Sendable
{
    public let asset: Asset
    public let valuation: Valuation

    public init(
        asset: Asset,
        valuation: Valuation
    ) {
        self.asset = asset
        self.valuation = valuation
    }
}

public struct OnboardingProgress:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumStep = 3

    public var step: Int
    public var reportingCurrency: Currency
    public var path: OnboardingPath?
    public var manualDraft:
        OnboardingManualDraft

    public init(
        step: Int = 0,
        reportingCurrency: Currency = .cny,
        path: OnboardingPath? = nil,
        manualDraft:
            OnboardingManualDraft = .init()
    ) {
        self.step = min(
            max(step, 0),
            Self.maximumStep
        )
        self.reportingCurrency =
            reportingCurrency
        self.path = path
        self.manualDraft = manualDraft
    }
}
