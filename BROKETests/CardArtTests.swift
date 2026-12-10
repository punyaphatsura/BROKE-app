//
//  CardArtTests.swift
//  BROKETests
//

import Testing
import UIKit
@testable import BROKE

struct CardArtTests {

    private func art(_ name: String) -> String? {
        CreditCard(name: name, searchName: "").artAssetName
    }

    @Test func artAssetName_seedCards() {
        #expect(art("UOB One Credit Card") == "card_uob_one")
        #expect(art("UOB Preferred Platinum") == "card_uob_preferred")
        #expect(art("CardX Up2Me") == "card_cardx_up2me")
        #expect(art("CardX JCB Platinum") == "card_cardx_jcb")
        #expect(art("KBank Titanium Mastercard") == "card_kbank_titanium")
        #expect(art("KTC Digital Platinum Mastercard") == "card_ktc_digital")
    }

    @Test func artAssetName_normalised() {
        #expect(art("  kbank titanium  mastercard ") == "card_kbank_titanium")
    }

    @Test func artAssetName_unknownIsNil() {
        #expect(art("My New Card") == nil)
    }

    @Test func artAssets_existInBundle() {
        #expect(CreditCard.artAssets.count == 6)
        for name in CreditCard.artAssets.values {
            #expect(UIImage(named: name) != nil, "\(name)")
        }
    }
}
