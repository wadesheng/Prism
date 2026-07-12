import CryptoKit
import Foundation

public struct AdvisorEvidenceCatalog: Codable, Equatable, Sendable {
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let allowedMetricIDs: [String]
    public let allowedAllocationIDs: [String]
    public let allowedGoalIDs: [String]
    public let officialNewsItemIDs: [String]
    public let proposalTaskIDs: [String]
    public let inputDigest: String
    public let maximumAllowedConfidence: Double
    public let integrityDigest: String

    public init(input: AdvisorAnalysisInput) throws {
        try self.init(
            sourceLedgerRevision: input.sourceLedgerRevision,
            formulaVersion: input.formulaVersion,
            allowedMetricIDs: input.metrics.map(\.id),
            allowedAllocationIDs: input.allocations.map(\.id),
            allowedGoalIDs: input.goals.map(\.id),
            officialNewsItemIDs: input.officialNewsItemIDs,
            proposalTaskIDs: input.proposal?.tasks.map(\.id) ?? [],
            inputDigest: input.canonicalDigest,
            maximumAllowedConfidence: input.maximumAllowedConfidence,
            suppliedIntegrityDigest: nil,
            requireCanonicalOrder: false
        )
    }

    private init(
        sourceLedgerRevision: Int,
        formulaVersion: String,
        allowedMetricIDs: [String],
        allowedAllocationIDs: [String],
        allowedGoalIDs: [String],
        officialNewsItemIDs: [String],
        proposalTaskIDs: [String],
        inputDigest: String,
        maximumAllowedConfidence: Double,
        suppliedIntegrityDigest: String?,
        requireCanonicalOrder: Bool
    ) throws {
        guard sourceLedgerRevision >= 0 else {
            throw AdvisorReportError.invalidField("catalog.sourceLedgerRevision")
        }
        let validFormulaVersion = try AdvisorReportValidation.displayText(
            formulaVersion, maximumBytes: 128, field: "catalog.formulaVersion"
        )
        guard allowedMetricIDs.count <= 200, allowedAllocationIDs.count <= AssetCategory.allCases.count,
              allowedGoalIDs.count <= 100,
              officialNewsItemIDs.count <= 20,
              proposalTaskIDs.count <= 24 else {
            throw AdvisorReportError.invalidCollection("catalog")
        }
        guard allowedMetricIDs.allSatisfy(AdvisorReportValidation.isStableID) else {
            throw AdvisorReportError.invalidField("catalog.allowedMetricIDs")
        }
        guard allowedAllocationIDs.allSatisfy(AdvisorReportValidation.isAllocationID) else {
            throw AdvisorReportError.invalidField("catalog.allowedAllocationIDs")
        }
        guard allowedGoalIDs.allSatisfy(AdvisorReportValidation.isStableID) else {
            throw AdvisorReportError.invalidField("catalog.allowedGoalIDs")
        }
        guard officialNewsItemIDs.allSatisfy(AdvisorReportValidation.isSHA256) else {
            throw AdvisorReportError.invalidField("catalog.officialNewsItemIDs")
        }
        guard proposalTaskIDs.allSatisfy(AdvisorReportValidation.isProposalTaskID) else {
            throw AdvisorReportError.invalidField("catalog.proposalTaskIDs")
        }
        guard AdvisorReportValidation.isSHA256(inputDigest) else {
            throw AdvisorReportError.invalidField("catalog.inputDigest")
        }
        guard maximumAllowedConfidence.isFinite,
              (0...0.8).contains(maximumAllowedConfidence),
              !(maximumAllowedConfidence == 0 && maximumAllowedConfidence.sign == .minus) else {
            throw AdvisorReportError.invalidField("catalog.maximumAllowedConfidence")
        }

        let canonicalMetrics = allowedMetricIDs.sorted()
        let canonicalAllocations = allowedAllocationIDs.sorted()
        let canonicalGoals = allowedGoalIDs.sorted()
        let canonicalNews = officialNewsItemIDs.sorted()
        let canonicalProposals = proposalTaskIDs.sorted()
        guard Set(allowedMetricIDs).count == allowedMetricIDs.count,
              Set(allowedAllocationIDs).count == allowedAllocationIDs.count,
              Set(allowedGoalIDs).count == allowedGoalIDs.count,
              Set(officialNewsItemIDs).count == officialNewsItemIDs.count,
              Set(proposalTaskIDs).count == proposalTaskIDs.count else {
            throw AdvisorReportError.invalidCollection("catalog")
        }
        if requireCanonicalOrder {
            guard allowedMetricIDs == canonicalMetrics else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.allowedMetricIDs")
            }
            guard allowedAllocationIDs == canonicalAllocations else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.allowedAllocationIDs")
            }
            guard allowedGoalIDs == canonicalGoals else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.allowedGoalIDs")
            }
            guard officialNewsItemIDs == canonicalNews else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.officialNewsItemIDs")
            }
            guard proposalTaskIDs == canonicalProposals else {
                throw AdvisorReportError.nonCanonicalCollection("catalog.proposalTaskIDs")
            }
        }

        let digest = try Self.digest(
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: validFormulaVersion,
            allowedMetricIDs: canonicalMetrics,
            allowedAllocationIDs: canonicalAllocations,
            allowedGoalIDs: canonicalGoals,
            officialNewsItemIDs: canonicalNews,
            proposalTaskIDs: canonicalProposals,
            inputDigest: inputDigest,
            maximumAllowedConfidence: maximumAllowedConfidence
        )
        if let suppliedIntegrityDigest, suppliedIntegrityDigest != digest {
            throw AdvisorReportError.derivedFieldMismatch("catalog.integrityDigest")
        }
        self.sourceLedgerRevision = sourceLedgerRevision
        self.formulaVersion = validFormulaVersion
        self.allowedMetricIDs = canonicalMetrics
        self.allowedAllocationIDs = canonicalAllocations
        self.allowedGoalIDs = canonicalGoals
        self.officialNewsItemIDs = canonicalNews
        self.proposalTaskIDs = canonicalProposals
        self.inputDigest = inputDigest
        self.maximumAllowedConfidence = maximumAllowedConfidence
        self.integrityDigest = digest
    }

    private struct DigestPayload: Encodable {
        let sourceLedgerRevision: Int
        let formulaVersion: String
        let allowedMetricIDs: [String]
        let allowedAllocationIDs: [String]
        let allowedGoalIDs: [String]
        let officialNewsItemIDs: [String]
        let proposalTaskIDs: [String]
        let inputDigest: String
        let maximumAllowedConfidence: Double
    }

    private static func digest(
        sourceLedgerRevision: Int,
        formulaVersion: String,
        allowedMetricIDs: [String],
        allowedAllocationIDs: [String],
        allowedGoalIDs: [String],
        officialNewsItemIDs: [String],
        proposalTaskIDs: [String],
        inputDigest: String,
        maximumAllowedConfidence: Double
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(DigestPayload(
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: formulaVersion,
            allowedMetricIDs: allowedMetricIDs,
            allowedAllocationIDs: allowedAllocationIDs,
            allowedGoalIDs: allowedGoalIDs,
            officialNewsItemIDs: officialNewsItemIDs,
            proposalTaskIDs: proposalTaskIDs,
            inputDigest: inputDigest,
            maximumAllowedConfidence: maximumAllowedConfidence
        ))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case sourceLedgerRevision
        case formulaVersion
        case allowedMetricIDs
        case allowedAllocationIDs
        case allowedGoalIDs
        case officialNewsItemIDs
        case proposalTaskIDs
        case inputDigest
        case maximumAllowedConfidence
        case integrityDigest
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder, keys: CodingKeys.allCases.map(\.rawValue), field: "catalog"
        )
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawFormulaVersion = try container.decode(String.self, forKey: .formulaVersion)
        try self.init(
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            formulaVersion: rawFormulaVersion,
            allowedMetricIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .allowedMetricIDs, limit: 200, field: "catalog.allowedMetricIDs"
            ),
            allowedAllocationIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .allowedAllocationIDs,
                limit: AssetCategory.allCases.count, field: "catalog.allowedAllocationIDs"
            ),
            allowedGoalIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .allowedGoalIDs, limit: 100,
                field: "catalog.allowedGoalIDs"
            ),
            officialNewsItemIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .officialNewsItemIDs, limit: 20, field: "catalog.officialNewsItemIDs"
            ),
            proposalTaskIDs: try AdvisorReportValidation.decodeBoundedArray(
                from: container, forKey: .proposalTaskIDs, limit: 24, field: "catalog.proposalTaskIDs"
            ),
            inputDigest: container.decode(String.self, forKey: .inputDigest),
            maximumAllowedConfidence: container.decode(Double.self, forKey: .maximumAllowedConfidence),
            suppliedIntegrityDigest: container.decode(String.self, forKey: .integrityDigest),
            requireCanonicalOrder: true
        )
        guard rawFormulaVersion == formulaVersion else {
            throw AdvisorReportError.invalidField("catalog.formulaVersion")
        }
    }
}
