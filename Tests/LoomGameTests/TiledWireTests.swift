import Foundation
import LoomTiledImport
import XCTest

final class TiledWireTests: XCTestCase {
    private func map(_ bytes: Data) -> String {
        """
        {"width":1,"height":1,"tilewidth":16,"tileheight":16,"tilesets":[{"firstgid":1,"image":"tiles.png","imagewidth":16,"imageheight":16,"tilecount":1,"columns":1}],"layers":[{"type":"tilelayer","name":"ground","encoding":"base64","compression":"zlib","data":"\(bytes.base64EncodedString())"}]}
        """
    }

    func testCompressedLayerRequiresExactStreamAndChecksum() throws {
        let bytes = Data([120, 156, 99, 100, 96, 96, 0, 0, 0, 8, 0, 2])
        XCTAssertEqual(try LoomTiled.parse(map(bytes)).layers.first?.gids, [1])
        XCTAssertThrowsError(try LoomTiled.parse(map(bytes + Data([0]))))
        for length in 0..<bytes.count {
            XCTAssertThrowsError(try LoomTiled.parse(map(bytes.prefix(length))))
        }
        var corrupt = bytes
        corrupt[corrupt.count - 1] ^= 1
        XCTAssertThrowsError(try LoomTiled.parse(map(corrupt)))
    }
}
