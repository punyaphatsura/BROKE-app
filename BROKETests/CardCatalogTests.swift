//
//  CardCatalogTests.swift
//  BROKETests
//

import Testing
import Foundation
import UIKit
@testable import BROKE

struct CardCatalogTests {
    private func entry(_ name: String, bank: String = "ยูโอบี", nameTH: String? = nil, network: String = "Visa") -> CatalogCard {
        CatalogCard(id: 1, bank: bank, name: name, nameTH: nameTH, network: network, reward: "Points",
                    image: URL(string: "https://example.com/a.png")!)
    }

    @Test func bundledCatalog_loadsEveryCard() {
        let all = CatalogCard.bundled
        #expect(all.count == 288)
        #expect(all.allSatisfy { !$0.name.isEmpty && !$0.name.contains("\n") && $0.image.scheme == "https" })
        #expect(all.contains { $0.name == "UOB ONE" && $0.network == "Mastercard" })
    }

    @Test func search_matchesNameThaiNameAndBank_ignoringCase() {
        let list = [entry("UOB ONE", nameTH: "ยูโอบี วัน"), entry("THE PASSION", bank: "กสิกรไทย")]
        #expect(CatalogCard.search(list, "uob one").map(\.name) == ["UOB ONE"])
        #expect(CatalogCard.search(list, "วัน").map(\.name) == ["UOB ONE"])
        #expect(CatalogCard.search(list, "กสิกร").map(\.name) == ["THE PASSION"])
        #expect(CatalogCard.search(list, "  ").count == 2)
    }

    @Test func newCard_prefillsNameSearchBankAndCatalogId() {
        let card = entry("UOB ONE", network: "Mastercard").newCard()
        #expect(card.name == "UOB ONE")
        #expect(card.searchName == "UOB ONE Mastercard credit card Thailand")
        #expect(card.bank == .uob)
        #expect(card.catalogId == 1)
    }

    @Test func bankMapping_knownThaiNames() {
        #expect(entry("x", bank: "กสิกรไทย").bankValue == .kbank)
        #expect(entry("x", bank: "กรุงเทพ").bankValue == .bbl)
        #expect(entry("x", bank: "บัตรกรุงศรีอยุธยา").bankValue == .bay)
        #expect(entry("x", bank: "บัตรกรุงไทย").bankValue == nil)
    }

    @Test func creditCard_oldDataDecodesWithoutCatalogId() throws {
        let data = try JSONEncoder().encode(CreditCard(name: "A", searchName: "A"))
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json.removeValue(forKey: "catalogId")
        let card = try JSONDecoder().decode(CreditCard.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(card.catalogId == nil)
    }
}

struct CardArtStoreTests {
    @Test func save_downscalesWideImage_andLoadsBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = CardArtStore(directory: dir)
        let big = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 1000), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f
        }()).image { ctx in UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000)) }
        let id = UUID()
        try store.save(big.pngData()!, for: id)
        let loaded = try #require(store.image(for: id))
        #expect(loaded.size.width * loaded.scale == CardArtStore.maxWidth)
        #expect(store.image(for: UUID()) == nil)
    }

    @Test func save_rejectsNonImageData() {
        let store = CardArtStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        #expect(throws: (any Error).self) { try store.save(Data("<html>".utf8), for: UUID()) }
    }
}
