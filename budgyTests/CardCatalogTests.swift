import Testing
@testable import budgy

@Suite("Card abbreviations")
struct CardCatalogTests {
    @Test("Bank names lead to the right card", arguments: [
        ("Chase Sapphire Preferred® Card", "Chase", "CSP"), ("CHASE FREEDOM UNLIMITED", "Chase", "CFU"), ("Freedom", "Chase", "CF"),
        ("Blue Cash Everyday®", "American Express", "BCE"), ("American Express Gold Card", "American Express", "Gold"),
        ("Delta SkyMiles® Platinum Card", "American Express", "DPlat"), ("Platinum Card®", "American Express", "Plat"),
        ("Platinum", "Capital One", "Plat"), ("Quicksilver", "Capital One", "QS"), ("QuicksilverOne", "Capital One", "QS1"),
        ("Venture X", "Capital One", "VX"), ("VentureOne", "Capital One", "V1"), ("Citi Double Cash® Card", "Citibank Online", "DC"),
        ("Citi Custom Cash® Card", "", "CCC"), ("Costco Anywhere Visa® Card by Citi", "Citibank Online", "Costco"),
        ("Customized Cash Rewards Visa Signature", "Bank of America", "CCR"), ("Cash+ Visa", "U.S. Bank", "Cash+"),
        ("Active Cash", "Wells Fargo", "AC"), ("Discover it", "Discover", "Disc"), ("Apple Card", "Goldman Sachs", "Apple"),
        ("JetBlue Plus Card", "Barclays - Cards", "JB+"), ("CSR", "Chase", "CSR"), ("Ink Business Preferred", "Chase", "CIP"),
        ("Prime Visa", "Chase", "Prime"), ("Blue Business Plus", "American Express", "BBP"),
    ])
    func finds(name: String, bank: String, short: String) {
        #expect(CardProduct.find(name: name, institution: bank)?.short == short)
    }

    @Test("A name that could be anyone's isn't guessed", arguments: [
        ("Travel Rewards", "Demo"), ("Gold", ""), ("CREDIT CARD", "Chase"), ("Purchase Card", "Citizens Bank"), ("Visa", "My Credit Union"),
    ])
    func unsure(name: String, bank: String) {
        #expect(CardProduct.find(name: name, institution: bank) == nil)
    }

    @Test("A card that isn't on the list gets its initials, or its one word")
    func initials() {
        #expect(CardProduct.initials(name: "Travel Rewards Visa", institution: "Demo") == "TR")
        #expect(CardProduct.initials(name: "CREDIT CARD", institution: "Chase") == "Chase")
        #expect(CardProduct.initials(name: "Hometown Visa", institution: "") == "Hometown")
        #expect(CardProduct.initials(name: "", institution: "") == "Card")
    }

    @Test("Every card has its own id, an abbreviation that fits, and is found by its own name")
    func catalog() {
        #expect(Set(CardProduct.all.map(\.id)).count == CardProduct.all.count)
        for card in CardProduct.all {
            #expect(card.short.count <= CardProduct.limit)
            #expect(CardProduct.find(name: card.name, institution: card.issuer == .other ? "" : card.issuer.rawValue)?.id == card.id, "\(card.name)")
        }
    }

    @Test("A typed abbreviation and a picked card win over the name")
    func chosen() {
        let card = Account(name: "CREDIT CARD", institution: "Chase", kind: .creditCard, balance: 0)
        #expect(card.shortLabel == "Chase" && card.product == nil)
        card.cardKey = "chase.csp"
        #expect(card.shortLabel == "CSP" && card.product?.name == "Sapphire Preferred")
        card.shortName = "Travel"
        #expect(card.shortLabel == "Travel" && card.product?.short == "CSP")
    }

    @Test("Two of the same card show their last digits")
    func twins() {
        let plans = ["1111", "2222"].map { mask in
            let card = Account(name: "Freedom Unlimited", institution: "Chase", kind: .creditCard, balance: 10, mask: mask)
            card.creditLimit = 100
            return CardPlan(card: card, owed: 10)
        }
        let summary = CardSummary(plans: plans)
        #expect(Set(summary.shown.map { summary.label(of: $0) }) == ["CFU 1111", "CFU 2222"])
    }
}
