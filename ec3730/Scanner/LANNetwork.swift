import Darwin
import Foundation

struct LANNetwork: Identifiable, Equatable, Sendable {
    let address: UInt32
    let mask: UInt32
    let interfaceIndex: UInt32
    let interfaceName: String

    init?(address: String, mask: String, interfaceIndex: UInt32, interfaceName: String) {
        guard let address = Self.number(address), let mask = Self.number(mask),
              mask != 0, mask < UInt32.max - 1,
              (UInt64(~mask) & (UInt64(~mask) + 1)) == 0 else { return nil }
        self.address = address
        self.mask = mask
        self.interfaceIndex = interfaceIndex
        self.interfaceName = interfaceName
    }

    var id: String {
        "\(interfaceIndex)/\(address)/\(mask)"
    }

    var base: UInt32 {
        address & mask
    }

    var broadcast: UInt32 {
        base | ~mask
    }

    var blockCount: Int {
        Int((UInt64(broadcast) - UInt64(base)) / 256 + 1)
    }

    var currentBlock: Int {
        Int((address - base) / 256)
    }

    var title: String {
        "\(interfaceName) · \(Self.string(address))"
    }

    var subnet: String {
        "\(Self.string(base))/\(mask.nonzeroBitCount)"
    }

    /// Limit each explicit discovery run to one block of at most 256 local addresses.
    func addresses(block: Int) -> [String] {
        guard (0 ..< blockCount).contains(block) else { return [] }
        let lower = max(UInt64(base) + 1, UInt64(base) + UInt64(block) * 256)
        let upper = min(UInt64(broadcast) - 1, UInt64(base) + UInt64(block) * 256 + 255)
        guard lower <= upper else { return [] }
        return (lower ... upper).map { Self.string(UInt32($0)) }
    }

    static func connected() -> [LANNetwork] {
        ScanLocalNetwork.connected().compactMap { network in
            guard network.address.family == AF_INET, !network.address.isLoopback else { return nil }
            var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
            guard if_indextoname(network.interfaceIndex, &name) != nil else { return nil }
            let address = network.address.bytes.map(String.init).joined(separator: ".")
            let mask = network.mask.bytes.map(String.init).joined(separator: ".")
            return LANNetwork(address: address, mask: mask, interfaceIndex: network.interfaceIndex,
                              interfaceName: String(cString: name))
        }.sorted { $0.title < $1.title }
    }

    static func number(_ address: String) -> UInt32? {
        guard let value = ScanIPAddress(literal: address), value.family == AF_INET else { return nil }
        return value.bytes.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    static func string(_ address: UInt32) -> String {
        [24, 16, 8, 0].map { String((address >> $0) & 255) }.joined(separator: ".")
    }
}
