import Foundation

public enum AdvisorReportLabelAvailability: String, Codable, Equatable, Sendable {
    case available
    case insufficientCoverage
    case noAccountData
    case notRecorded
}

public enum AdvisorAccountEvidenceLabelKind: String, Codable, Equatable, Sendable {
    case account
    case institution
}

public struct AdvisorReportLabelSnapshotEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String { evidenceID }
    public let evidenceID: String
    public let kind: AdvisorAccountEvidenceLabelKind
    public let accountName: String?
    public let institutionName: String?

    init(
        evidenceID: String,
        kind: AdvisorAccountEvidenceLabelKind,
        accountName: String?,
        institutionName: String?
    ) throws {
        guard AdvisorAnalysisInputDisclosure.isOpaqueAccountEvidenceID(evidenceID) else {
            throw AdvisorReportError.invalidField("labelSnapshot.evidenceID")
        }
        let accountName = try accountName.map {
            try AdvisorReportValidation.displayText(
                $0,
                maximumBytes: 256,
                field: "labelSnapshot.accountName"
            )
        }
        let institutionName = try institutionName.map {
            try AdvisorReportValidation.displayText(
                $0,
                maximumBytes: 256,
                field: "labelSnapshot.institutionName"
            )
        }
        switch kind {
        case .account:
            guard evidenceID.hasPrefix("account.maximum.evidence:"),
                  accountName != nil else {
                throw AdvisorReportError.invalidField("labelSnapshot.accountName")
            }
        case .institution:
            guard evidenceID.hasPrefix("institution.maximum.evidence:"),
                  accountName == nil,
                  institutionName != nil else {
                throw AdvisorReportError.invalidField("labelSnapshot.institutionName")
            }
        }
        self.evidenceID = evidenceID
        self.kind = kind
        self.accountName = accountName
        self.institutionName = institutionName
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case evidenceID, kind, accountName, institutionName
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "labelSnapshot.entry"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            evidenceID: values.decode(String.self, forKey: .evidenceID),
            kind: values.decode(AdvisorAccountEvidenceLabelKind.self, forKey: .kind),
            accountName: values.decodeIfPresent(String.self, forKey: .accountName),
            institutionName: values.decodeIfPresent(String.self, forKey: .institutionName)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(evidenceID, forKey: .evidenceID)
        try values.encode(kind, forKey: .kind)
        try values.encode(accountName, forKey: .accountName)
        try values.encode(institutionName, forKey: .institutionName)
    }
}

public struct AdvisorReportLabelSnapshot: Codable, Equatable, Sendable {
    public let availability: AdvisorReportLabelAvailability
    public let entries: [AdvisorReportLabelSnapshotEntry]

    public static let notRecorded = try! AdvisorReportLabelSnapshot(
        availability: .notRecorded,
        entries: []
    )

    init(
        availability: AdvisorReportLabelAvailability,
        entries: [AdvisorReportLabelSnapshotEntry]
    ) throws {
        guard entries.count <= 2,
              Set(entries.map(\.evidenceID)).count == entries.count,
              entries == entries.sorted(by: { $0.evidenceID < $1.evidenceID }) else {
            throw AdvisorReportError.invalidCollection("labelSnapshot.entries")
        }
        if availability == .noAccountData || availability == .notRecorded {
            guard entries.isEmpty else {
                throw AdvisorReportError.invalidCollection("labelSnapshot.entries")
            }
        }
        self.availability = availability
        self.entries = entries
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case availability, entries
    }

    public init(from decoder: Decoder) throws {
        try AdvisorReportValidation.requireKnownKeys(
            decoder,
            keys: CodingKeys.allCases.map(\.rawValue),
            field: "labelSnapshot"
        )
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            availability: values.decode(AdvisorReportLabelAvailability.self, forKey: .availability),
            entries: try AdvisorReportValidation.decodeBoundedArray(
                from: values,
                forKey: .entries,
                limit: 2,
                field: "labelSnapshot.entries"
            )
        )
    }

    func entry(for evidenceID: String) -> AdvisorReportLabelSnapshotEntry? {
        entries.first { $0.evidenceID == evidenceID }
    }

    func validate(against candidate: AdvisorReportCandidate) throws {
        let citedEvidenceIDs = candidate.citedMetricIDs.filter(
            AdvisorAnalysisInputDisclosure.isOpaqueAccountEvidenceID
        )
        let snapshotEvidenceIDs = Set(entries.map(\.evidenceID))
        guard snapshotEvidenceIDs == citedEvidenceIDs else {
            throw AdvisorReportError.invalidCollection("labelSnapshot.citations")
        }
    }
}

extension AdvisorReportCandidate {
    var citedMetricIDs: Set<String> {
        var statements: [AdvisorStatementCandidate] = [conclusion]
        statements.append(contentsOf: support)
        statements.append(contentsOf: counterevidence)
        statements.append(contentsOf: advantages)
        statements.append(contentsOf: risks)
        statements.append(contentsOf: dataGaps)
        statements.append(contentsOf: triggers)
        statements.append(contentsOf: reviewConditions)

        var metricIDs: Set<String> = []
        for statement in statements {
            metricIDs.formUnion(statement.metricIDs)
        }
        for scenario in scenarios {
            metricIDs.formUnion(scenario.metricIDs)
        }
        for plan in plans {
            metricIDs.formUnion(plan.metricIDs)
        }
        return metricIDs
    }

}
