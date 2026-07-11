import Foundation

func prismDecodeBoundedArray<Element: Decodable, Key: CodingKey>(
    _ type: Element.Type,
    from container: KeyedDecodingContainer<Key>,
    forKey key: Key,
    maximumCount: Int,
    description: String
) throws -> [Element] {
    let nestedDecoder = try container.superDecoder(forKey: key)
    var nested = try nestedDecoder.unkeyedContainer()
    if let count = nested.count, count > maximumCount {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: description
        )
    }
    var values: [Element] = []
    values.reserveCapacity(min(nested.count ?? 0, maximumCount))
    while !nested.isAtEnd, values.count <= maximumCount {
        values.append(try nested.decode(type))
    }
    guard nested.isAtEnd, values.count <= maximumCount else {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: description
        )
    }
    return values
}
