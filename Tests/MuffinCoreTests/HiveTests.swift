import Foundation
@testable import MuffinCore
import XCTest

/// Smallest valid hive: ROOT key with no subkeys and one security cell.
func emptyHive() -> Data {
    var b = [UInt8](repeating: 0, count: 8192)
    b.replaceSubrange(0..<4, with: Array("regf".utf8))
    put32(&b, 4, 1); put32(&b, 8, 1)
    put32(&b, 20, 1); put32(&b, 24, 5); put32(&b, 32, 1)
    put32(&b, 36, 0x20); put32(&b, 40, 4096); put32(&b, 44, 1)
    let bin = 4096
    b.replaceSubrange(bin..<bin + 4, with: Array("hbin".utf8))
    put32(&b, bin + 8, 4096)
    // ROOT nk at cell 0x20 (88 bytes), sk at 0x78 (24 bytes), the rest free.
    let nk = bin + 0x20
    put32(&b, nk, UInt32(bitPattern: -88))
    b.replaceSubrange(nk + 4..<nk + 6, with: Array("nk".utf8))
    put16(&b, nk + 6, 0x2C)
    for o in [32, 36] { put32(&b, nk + o, 0xFFFF_FFFF) }            // subkey lists
    put32(&b, nk + 44, 0xFFFF_FFFF)                                   // values list
    put32(&b, nk + 48, 0x78)                                          // sk
    put32(&b, nk + 52, 0xFFFF_FFFF)
    put16(&b, nk + 76, 4)
    b.replaceSubrange(nk + 80..<nk + 84, with: Array("ROOT".utf8))
    let sk = bin + 0x78
    put32(&b, sk, UInt32(bitPattern: -24))
    b.replaceSubrange(sk + 4..<sk + 6, with: Array("sk".utf8))
    put32(&b, sk + 8, 0x78); put32(&b, sk + 12, 0x78); put32(&b, sk + 16, 1)
    put32(&b, bin + 0x90, UInt32(4096 - 0x90))
    var sum: UInt32 = 0
    for i in 0..<127 { sum ^= u32(b, 4 * i) }
    put32(&b, 508, sum)
    return Data(b)
}

/// Independent reader: walks every hbin (sizes must tile the file) and resolves a key path.
struct HiveReader {
    let b: [UInt8]
    init(_ d: Data) throws {
        b = [UInt8](d)
        var p = 4096, cells = 0
        while p < b.count {
            XCTAssertEqual(Array(b[p..<p + 4]), Array("hbin".utf8))
            XCTAssertEqual(Int(u32(b, p + 4)), p - 4096)
            let end = p + Int(u32(b, p + 8))
            var c = p + 32
            while c < end { let s = Int(Int32(bitPattern: u32(b, c))); XCTAssertNotEqual(s, 0); c += abs(s); cells += 1 }
            XCTAssertEqual(c, end, "cells must tile the bin")
            p = end
        }
        XCTAssertEqual(p, 4096 + Int(u32(b, 40)))
        var sum: UInt32 = 0
        for i in 0..<127 { sum ^= u32(b, 4 * i) }
        XCTAssertEqual(sum, u32(b, 508))
        XCTAssertEqual(u32(b, 4), u32(b, 8))
    }
    func cell(_ o: UInt32) -> Int { 4096 + Int(o) + 4 }
    func name(_ nk: Int) -> String { String(decoding: b[nk + 76..<nk + 76 + Int(u16(b, nk + 72))], as: UTF8.self) }
    func subkeys(_ nk: Int) -> [Int] {
        let n = Int(u32(b, nk + 20))
        guard n > 0 else { return [] }
        let l = cell(u32(b, nk + 28))
        XCTAssertEqual(Int(u16(b, l + 2)), n)
        return (0..<n).map { cell(u32(b, l + 4 + 8 * $0)) }
    }
    func key(_ path: [String]) -> Int? {
        var k = cell(u32(b, 36))
        for p in path {
            guard let next = subkeys(k).first(where: { name($0).caseInsensitiveCompare(p) == .orderedSame }) else { return nil }
            XCTAssertEqual(cell(u32(b, next + 16)), k, "parent link")
            k = next
        }
        return k
    }
    func dword(_ nk: Int, _ value: String) -> UInt32? {
        let list = cell(u32(b, nk + 40))
        for i in 0..<Int(u32(b, nk + 36)) {
            let vk = cell(u32(b, list + 4 * i))
            if String(decoding: b[vk + 20..<vk + 20 + Int(u16(b, vk + 2))], as: UTF8.self) == value,
               u32(b, vk + 12) == 4, u32(b, vk + 4) == 0x8000_0004 { return u32(b, vk + 8) }
        }
        return nil
    }
}

final class HiveTests: XCTestCase {
    func testAddLabConfigUnderSetup() throws {
        var h = try Hive.addKey(emptyHive(), parent: [], name: "Setup", dwords: [])
        for k in ["Pid", "AllowStart", "SETUPCL", "Zeta"] { h = try Hive.addKey(h, parent: [], name: k, dwords: []) }
        for k in ["Pid", "AllowStart"] { h = try Hive.addKey(h, parent: ["setup"], name: k, dwords: []) }
        h = try Hive.addKey(h, parent: ["Setup"], name: "LabConfig", dwords: Unattend.bypassNames.map { ($0, 1) })

        let r = try HiveReader(h)
        XCTAssertEqual(r.subkeys(r.key([])!).map(r.name), ["AllowStart", "Pid", "Setup", "SETUPCL", "Zeta"], "sorted, case-insensitive")
        let setup = try XCTUnwrap(r.key(["Setup"]))
        XCTAssertEqual(r.subkeys(setup).map(r.name), ["AllowStart", "LabConfig", "Pid"])
        let lab = try XCTUnwrap(r.key(["SETUP", "labconfig"]))
        for n in Unattend.bypassNames { XCTAssertEqual(r.dword(lab, n), 1, n) }
        XCTAssertEqual(u32(r.b, r.cell(0x78) + 12), 9, "every new key references the root's security cell")
        XCTAssertEqual(u32(r.b, setup + 52) & 0xFFFF, 20, "longest subkey name, UTF-16 bytes")

        XCTAssertThrowsError(try Hive.addKey(h, parent: ["Setup"], name: "LabConfig", dwords: []))
        XCTAssertThrowsError(try Hive.addKey(h, parent: ["Nope"], name: "X", dwords: []))
        XCTAssertThrowsError(try Hive.addKey(Data(count: 4096), parent: [], name: "X", dwords: []))
    }

    /// Real hive from a Windows ISO: MUFFIN_TEST_HIVE=path/to/SYSTEM (writes SYSTEM.patched next to it).
    func testRealSystemHive() throws {
        guard let path = ProcessInfo.processInfo.environment["MUFFIN_TEST_HIVE"] else { throw XCTSkip("MUFFIN_TEST_HIVE not set") }
        let h = try Hive.addKey(Data(contentsOf: URL(fileURLWithPath: path)), parent: ["Setup"], name: "LabConfig",
                                dwords: Unattend.bypassNames.map { ($0, 1) })
        let r = try HiveReader(h)
        let lab = try XCTUnwrap(r.key(["Setup", "LabConfig"]))
        for n in Unattend.bypassNames { XCTAssertEqual(r.dword(lab, n), 1, n) }
        try h.write(to: URL(fileURLWithPath: path + ".patched"))
    }
}
