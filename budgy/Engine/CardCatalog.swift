import Foundation

/// A credit card people know by name: what it's called for short, and roughly what it looks like.
struct CardProduct: Identifiable, Equatable {
    /// The one shape on the card's icon.
    enum Mark { case plain, medallion, facet, swoosh, rays, waves, band, ring, corner, tiles, base }

    enum Issuer: String, CaseIterable {
        case chase = "Chase", amex = "American Express", capitalOne = "Capital One", citi = "Citi", bofa = "Bank of America"
        case wells = "Wells Fargo", usBank = "U.S. Bank", discover = "Discover", barclays = "Barclays", other = "Other"

        /// How banks spell it.
        fileprivate var spellings: [String] {
            switch self {
            case .chase: ["chase", "jpmorgan"]
            case .amex: ["american express", "amex"]
            case .capitalOne: ["capital one", "capitalone"]
            case .citi: ["citi", "citibank", "citicards"]
            case .bofa: ["bank of america", "bofa"]
            case .wells: ["wells fargo"]
            case .usBank: ["u s bank", "us bank", "usbank"]
            case .discover: ["discover"]
            case .barclays: ["barclays", "barclaycard", "barclay"]
            case .other: []
            }
        }
    }

    var issuer: Issuer
    /// What people call it: CSP, CFU, BCP.
    var short: String
    var name: String
    /// Words its name has to have. Each set is another way to spell it.
    fileprivate var words: [[String]]
    var color: UInt32
    var second: UInt32
    var mark: Mark

    /// Saved with an account, so never change a card's issuer or abbreviation here without moving the saved ones.
    var id: String { "\(issuer).\(short.lowercased())" }

    fileprivate init(_ issuer: Issuer, _ short: String, _ name: String, _ words: String, _ color: UInt32, _ second: UInt32, _ mark: Mark) {
        (self.issuer, self.short, self.name, self.color, self.second, self.mark) = (issuer, short, name, color, second, mark)
        self.words = words.split(separator: "/").map { $0.split(separator: " ").map(String.init) }
    }
}

extension CardProduct {
    static func with(id: String) -> CardProduct? { id.isEmpty ? nil : all.first { $0.id == id } }

    /// The card a bank's name means, like "Chase Freedom Unlimited® Visa". Nil when it could be anything.
    static func find(name: String, institution: String) -> CardProduct? {
        let spoken = plain(name), text = " \(plain(institution)) \(spoken) ", squashed = spoken.replacing(" ", with: "")
        let issuer = Issuer.allCases.first { $0.spellings.contains { text.contains(" \($0) ") } }
        let cards = issuer.map { issuer in all.filter { $0.issuer == issuer || $0.issuer == .other } } ?? all
        if issuer != nil || !vague.contains(spoken), let exact = cards.first(where: { plain($0.short) == spoken }) { return exact }
        var best: (card: CardProduct, score: Int)?
        for card in cards {
            for words in card.words where words.allSatisfy(squashed.contains) {
                // Without a bank, "Gold" or "Travel Rewards" could be anyone's.
                if issuer == nil, card.issuer != .other, words.allSatisfy(vague.contains) { continue }
                let score = words.reduce(0) { $0 + $1.count }
                if score > best?.score ?? 0 { best = (card, score) }
            }
        }
        return best?.card
    }

    /// For a card that isn't on the list: its initials, or its one word.
    static func initials(name: String, institution: String) -> String {
        let bank = Set(plain(institution).split(separator: " ").map(String.init))
        let words = plain(name).split(separator: " ").map(String.init).filter { !filler.contains($0) && !bank.contains($0) }
        if words.count > 1 { return String(words.prefix(4).compactMap(\.first)).uppercased() }
        let word = words.first ?? plain(institution).split(separator: " ").first.map(String.init) ?? "card"
        return String(word.prefix(limit)).capitalized
    }

    /// The longest abbreviation there's room for.
    static let limit = 8

    private static let vague: Set = ["gold", "platinum", "green", "travel", "rewards", "cash", "unlimited", "customized", "premium", "elite", "preferred",
                                     "business", "everyday", "blue", "select", "strata", "reserve", "connect", "go", "plus", "premier", "it", "slate", "leverage", "attune"]
    private static let filler: Set = ["card", "credit", "visa", "mastercard", "signature", "infinite", "world", "the", "by", "from", "and", "of", "account", "r", "tm", "sm"]

    /// Lowercase words only, with "+" spelled out.
    private static func plain(_ text: String) -> String {
        let spelled = text.lowercased().replacing("+", with: "plus").replacing("'", with: "").replacing("’", with: "")
        return spelled.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : " " }.split(separator: " ").map { String($0) }.joined(separator: " ")
    }
}

// MARK: - The cards

// Names and colors were read off each card's picture on offeroptimist.com in January 2027. The well-known abbreviations come from
// the glossaries at uscreditcardguide.com, doctorofcredit.com, financebuzz.com and 10xtravel.com; the rest follow the same habit.
// Cards marked "no picture" are drawn from memory.
extension CardProduct {
    static let all: [CardProduct] = chase + amex + capitalOne + citi + bofa + wells + usBank + discover + barclays + other

    private static let chase: [CardProduct] = [
        .init(.chase, "CSP", "Sapphire Preferred", "sapphire preferred", 0x0A3C6E, 0x3F8FD0, .rays),
        .init(.chase, "CSR", "Sapphire Reserve", "sapphire reserve", 0x040E2D, 0x1F5C96, .rays),
        .init(.chase, "CFU", "Freedom Unlimited", "freedom unlimited", 0x16213F, 0x2F6FC0, .swoosh),
        .init(.chase, "CFF", "Freedom Flex", "freedom flex", 0x0C95CE, 0x6CCBF0, .swoosh),
        .init(.chase, "CF", "Freedom", "freedom", 0x1B5FA8, 0x6FB4E6, .swoosh), // no picture
        .init(.chase, "Slate", "Slate", "slate", 0x4A5763, 0x8394A3, .facet), // no picture
        .init(.chase, "Prime", "Amazon Prime Visa", "amazon/prime visa/primevisa", 0x12264A, 0x2F9FD8, .swoosh),
        .init(.chase, "UA", "United Explorer", "united explorer/united", 0x14346A, 0x4F7DBB, .waves),
        .init(.chase, "UG", "United Gateway", "united gateway", 0xACADAF, 0xE4E4E5, .waves),
        .init(.chase, "UQ", "United Quest", "united quest", 0x56386A, 0x8E6FA3, .waves),
        .init(.chase, "UC", "United Club", "united club", 0x2D2A2B, 0x6B6768, .waves),
        .init(.chase, "SWP", "Southwest Plus", "southwest plus/southwest", 0x6D7377, 0xC4C9CC, .swoosh),
        .init(.chase, "SWPR", "Southwest Premier", "southwest premier", 0x233171, 0x7C8FD0, .swoosh),
        .init(.chase, "SWPP", "Southwest Priority", "southwest priority", 0x1B2952, 0x6E86B8, .swoosh),
        .init(.chase, "Hyatt", "World of Hyatt", "hyatt", 0xA4A4A6, 0x2E6FB7, .corner),
        .init(.chase, "IHG", "IHG One Rewards Premier", "ihg premier/ihg", 0x6F8A98, 0xB4C4CC, .base),
        .init(.chase, "IHGT", "IHG One Rewards Traveler", "ihg traveler", 0xCBCBCB, 0xF0F1F1, .base),
        .init(.chase, "Bold", "Marriott Bonvoy Bold", "bonvoy bold/marriott bold", 0x538498, 0x8FB4C3, .waves),
        .init(.chase, "MBB", "Marriott Bonvoy Boundless", "boundless/marriott/bonvoy", 0x0C3047, 0x4B7C95, .waves),
        .init(.chase, "MBBT", "Marriott Bonvoy Bountiful", "bountiful", 0x1B3144, 0xD98A5F, .waves),
        .init(.chase, "BA", "British Airways", "british airways", 0x0A1838, 0x4A6FB0, .swoosh),
        .init(.chase, "EI", "Aer Lingus", "aer lingus", 0x005D6B, 0x4FA79B, .corner),
        .init(.chase, "IB", "Iberia", "iberia", 0xB11926, 0xF0B63A, .corner),
        .init(.chase, "AC", "Aeroplan", "aeroplan", 0x4C4F54, 0x8B8E94, .facet),
        .init(.chase, "Disney", "Disney", "disney", 0x2E356D, 0x6F94D2, .base),
        .init(.chase, "DisPr", "Disney Premier", "disney premier", 0x30478F, 0x93AEDD, .base),
        .init(.chase, "RC", "Ritz-Carlton", "ritz", 0x1E2A3C, 0x8C9AB0, .plain), // no picture
        .init(.chase, "CIC", "Ink Business Cash", "ink cash", 0x2B4257, 0x7FA3BE, .swoosh), // no picture
        .init(.chase, "CIU", "Ink Business Unlimited", "ink unlimited", 0x3D7EA6, 0x9CC8E0, .swoosh), // no picture
        .init(.chase, "CIP", "Ink Business Preferred", "ink preferred", 0x1C2733, 0x5E88A8, .swoosh), // no picture
    ]

    private static let amex: [CardProduct] = [
        .init(.amex, "Plat", "Platinum", "platinum", 0xCED1D2, 0x8D9193, .medallion),
        .init(.amex, "Gold", "Gold", "gold", 0xC9B66E, 0x8F7C36, .medallion),
        .init(.amex, "Green", "Green", "green", 0xB0D3B4, 0x5E9468, .medallion),
        .init(.amex, "BCP", "Blue Cash Preferred", "blue cash preferred", 0x12192C, 0x4B6AA8, .medallion),
        .init(.amex, "BCE", "Blue Cash Everyday", "blue cash everyday/blue cash", 0x2A6EB3, 0x9CC9EE, .medallion),
        .init(.amex, "Magnet", "Cash Magnet", "cash magnet", 0x314C8F, 0x8FAEDD, .medallion),
        .init(.amex, "ED", "EveryDay", "everyday", 0xDCE8F1, 0x8FB0CC, .rays),
        .init(.amex, "EDP", "EveryDay Preferred", "everyday preferred", 0xE6EDF2, 0x7E97AC, .rays),
        .init(.amex, "DBlue", "Delta SkyMiles Blue", "delta blue/skymiles blue", 0x0F376D, 0x2F7FC0, .facet),
        .init(.amex, "DGold", "Delta SkyMiles Gold", "delta gold/skymiles gold", 0xC7B05A, 0x8E7A32, .facet),
        .init(.amex, "DPlat", "Delta SkyMiles Platinum", "delta platinum/skymiles platinum", 0xA8B0B4, 0x6B7477, .facet),
        .init(.amex, "DRes", "Delta SkyMiles Reserve", "delta reserve/skymiles reserve", 0x3A244E, 0x7A5A9C, .facet),
        .init(.amex, "HH", "Hilton Honors", "hilton", 0x1B62A8, 0x49B9E4, .corner),
        .init(.amex, "Surpass", "Hilton Honors Surpass", "hilton surpass/surpass", 0x0B4688, 0x8A5FB0, .base),
        .init(.amex, "Aspire", "Hilton Honors Aspire", "hilton aspire/aspire", 0x125099, 0x0490CE, .base),
        .init(.amex, "Brill", "Marriott Bonvoy Brilliant", "brilliant/marriott/bonvoy", 0x141414, 0xD9774F, .waves),
        .init(.amex, "Bevy", "Marriott Bonvoy Bevy", "bonvoy bevy/marriott bevy", 0x4F504E, 0xE08A5C, .waves),
        .init(.amex, "Schwab", "Schwab Investor", "schwab", 0x344D6F, 0x8FA3BE, .medallion),
        .init(.amex, "BizPlat", "Business Platinum", "business platinum", 0xD6D9DA, 0x6F7375, .medallion),
        .init(.amex, "BizGold", "Business Gold", "business gold", 0xBFA650, 0x6E5B1E, .medallion),
        .init(.amex, "BizGreen", "Business Green", "business green", 0x8CC4AE, 0x3E7A63, .medallion),
        .init(.amex, "BBP", "Blue Business Plus", "blue business plus", 0x2D4F8C, 0x8CAAD8, .medallion),
        .init(.amex, "BBC", "Blue Business Cash", "blue business cash", 0x33548F, 0x9DB8E0, .medallion),
        .init(.amex, "Lowes", "Lowe's Business Rewards", "lowes", 0x1E2A44, 0xC3CAD6, .corner),
    ]

    private static let capitalOne: [CardProduct] = [
        .init(.capitalOne, "VX", "Venture X", "venture x/venturex", 0x0A2C45, 0x2C6E93, .facet),
        .init(.capitalOne, "Venture", "Venture", "venture", 0x012B51, 0x2A5F9E, .ring),
        .init(.capitalOne, "V1", "VentureOne", "ventureone/venture one", 0x124774, 0x2F83B8, .ring),
        .init(.capitalOne, "Savor", "Savor", "savor", 0x9B4433, 0xCB7247, .base),
        .init(.capitalOne, "SavorOne", "SavorOne", "savorone/savor one", 0xB0603E, 0xDB9468, .base), // no picture
        .init(.capitalOne, "QS", "Quicksilver", "quicksilver", 0x898C8D, 0xC2C5C6, .base),
        .init(.capitalOne, "QS1", "QuicksilverOne", "quicksilverone/quicksilver one", 0x717575, 0xADB1B2, .base), // no picture
        .init(.capitalOne, "Plat", "Platinum", "platinum", 0x5F6B77, 0xA3AEB9, .base), // no picture
        .init(.capitalOne, "Spark", "Spark Cash", "spark", 0x14532D, 0x3E8F5A, .base),
        .init(.capitalOne, "SparkM", "Spark Miles", "spark miles", 0x123A86, 0x3E78CC, .base),
    ]

    private static let citi: [CardProduct] = [
        .init(.citi, "DC", "Double Cash", "double cash/doublecash", 0x0F4A86, 0x3F9A5C, .swoosh),
        .init(.citi, "CCC", "Custom Cash", "custom cash", 0x0272B2, 0x5FC1EA, .swoosh),
        .init(.citi, "Strata", "Strata", "strata", 0xDDE3EA, 0x9AA3AE, .waves),
        .init(.citi, "SP", "Strata Premier", "strata premier/citi premier/premier", 0x5A595F, 0xA9A8AD, .waves),
        .init(.citi, "SE", "Strata Elite", "strata elite", 0x0F1110, 0xAEAFB0, .waves),
        .init(.citi, "AA", "AAdvantage Platinum Select", "aadvantage platinum/aadvantage", 0xA0A0A0, 0x565656, .facet),
        .init(.citi, "AAExec", "AAdvantage Executive", "aadvantage executive", 0x2D2D2D, 0x717170, .facet),
        .init(.citi, "MileUp", "AAdvantage MileUp", "aadvantage mileup/mileup", 0x05778B, 0x4FB6BE, .facet),
        .init(.citi, "Globe", "AAdvantage Globe", "aadvantage globe", 0x192A2D, 0x527076, .facet),
        .init(.citi, "AABiz", "AAdvantage Business", "aadvantage business", 0x77797A, 0xB9BBBC, .facet),
        .init(.citi, "Costco", "Costco Anywhere Visa", "costco", 0x8E9499, 0xC8364A, .corner), // no picture
        .init(.citi, "Simplic", "Simplicity", "simplicity", 0x2C6FB0, 0xA9CDEB, .swoosh), // no picture
        .init(.citi, "Diamond", "Diamond Preferred", "diamond preferred", 0x6E7A86, 0xC3CCD4, .facet), // no picture
        .init(.citi, "ATT", "AT&T Points Plus", "at t/att points", 0x02AEEC, 0x9BE0F9, .rays),
    ]

    private static let bofa: [CardProduct] = [
        .init(.bofa, "CCR", "Customized Cash Rewards", "customized cash/cash rewards", 0xB1132C, 0xDE4A5C, .facet),
        .init(.bofa, "UCR", "Unlimited Cash Rewards", "unlimited cash", 0x96979A, 0xC6C7C9, .facet),
        .init(.bofa, "TR", "Travel Rewards", "travel rewards", 0x14387D, 0x3C76C8, .facet),
        .init(.bofa, "PR", "Premium Rewards", "premium rewards", 0x2F3031, 0x6C6E70, .facet),
        .init(.bofa, "PRE", "Premium Rewards Elite", "premium rewards elite", 0x1C191A, 0xB4B5B8, .plain),
        .init(.bofa, "BoA", "BankAmericard", "bankamericard", 0xDADCE0, 0xC8203A, .corner), // no picture
        .init(.bofa, "Ascent", "Atmos Rewards Ascent", "ascent/alaska", 0x162A51, 0x7FA4D6, .ring),
        .init(.bofa, "Summit", "Atmos Rewards Summit", "summit", 0x0B0C0E, 0xA7B4B8, .ring),
        .init(.bofa, "Spirit", "Free Spirit", "spirit", 0x231F20, 0xF2D21B, .corner),
        .init(.bofa, "AFKL", "Air France KLM", "air france/klm", 0x292D37, 0x7D8AA3, .base),
    ]

    private static let wells: [CardProduct] = [
        .init(.wells, "AC", "Active Cash", "active cash", 0x7C7A7A, 0xD9A441, .band),
        .init(.wells, "AG", "Autograph", "autograph", 0x4F2364, 0xD1495B, .band),
        .init(.wells, "AGJ", "Autograph Journey", "autograph journey", 0x3E2268, 0xC2497A, .band),
        .init(.wells, "Reflect", "Reflect", "reflect", 0x2E6C8E, 0x8FC3D6, .band), // no picture
        .init(.wells, "Attune", "Attune", "attune", 0x2F6B57, 0x9CCBB0, .band), // no picture
        .init(.wells, "Choice", "Choice Privileges", "choice", 0xE9E4E0, 0xE88B3A, .swoosh),
        .init(.wells, "ChoiceS", "Choice Privileges Select", "choice select", 0x272E2D, 0xCBCBCD, .ring),
        .init(.wells, "OneKey", "One Key", "one key/onekey", 0x282E59, 0x7480C4, .corner),
        .init(.wells, "OneKey+", "One Key+", "one key plus/onekeyplus", 0x171B46, 0xE8C34A, .corner),
        .init(.wells, "Signify", "Signify Business Cash", "signify", 0x5B5F66, 0xC9A24A, .band), // no picture
    ]

    private static let usBank: [CardProduct] = [
        .init(.usBank, "AR", "Altitude Reserve", "altitude reserve", 0x797169, 0xA9A196, .base),
        .init(.usBank, "Connect", "Altitude Connect", "altitude connect", 0x1B2E86, 0x5B7BE0, .base),
        .init(.usBank, "AltGo", "Altitude Go", "altitude go", 0xC10230, 0xFEFCFC, .ring),
        .init(.usBank, "Cash+", "Cash+", "cashplus", 0x14294C, 0xC9203B, .corner),
        .init(.usBank, "Smartly", "Smartly", "smartly", 0x0A0A0C, 0xB22A3C, .tiles),
        .init(.usBank, "Shopper", "Shopper Cash Rewards", "shopper", 0x0178BE, 0x8CC5EA, .tiles),
        .init(.usBank, "Skypass", "Skypass", "skypass", 0x24585A, 0x6FA9A2, .swoosh),
        .init(.usBank, "Triple", "Triple Cash Rewards", "triple cash", 0x2D7FC4, 0x8FC4EC, .base),
        .init(.usBank, "Lev", "Business Leverage", "leverage", 0x2F6E68, 0x7DB3AA, .base),
    ]

    private static let discover: [CardProduct] = [
        .init(.discover, "Disc", "Discover it", "discover it/discover/it cash", 0x712737, 0xE58A2E, .ring),
        .init(.discover, "DiscM", "Discover it Miles", "discover miles/miles", 0x2B5C86, 0xE58A2E, .ring), // no picture
        .init(.discover, "Chrome", "Discover it Chrome", "discover chrome/chrome", 0x6D7177, 0xE58A2E, .ring), // no picture
    ]

    private static let barclays: [CardProduct] = [
        .init(.barclays, "Aviator", "AAdvantage Aviator Red", "aviator", 0x1C1C1C, 0xD82B29, .corner),
        .init(.barclays, "A+", "Arrival Plus", "arrival", 0x1D3557, 0x6F9CC9, .swoosh), // no picture
        .init(.barclays, "JB", "JetBlue", "jetblue", 0x10478E, 0x7DB2DF, .tiles),
        .init(.barclays, "JB+", "JetBlue Plus", "jetblue plus", 0x192757, 0x488CCA, .tiles),
        .init(.barclays, "JBP", "JetBlue Premier", "jetblue premier", 0x909090, 0xCECECE, .tiles),
        .init(.barclays, "WE", "Wyndham Earner", "wyndham", 0xADD7ED, 0x5A9CC6, .base),
        .init(.barclays, "WE+", "Wyndham Earner Plus", "wyndham plus", 0x1C7DDE, 0x8FC4F5, .base),
        .init(.barclays, "HA", "Hawaiian Airlines", "hawaiian", 0x10A39A, 0xE58FB0, .swoosh),
        .init(.barclays, "F9", "Frontier Airlines", "frontier", 0x027452, 0x23AAE1, .facet),
        .init(.barclays, "EK", "Emirates Skywards", "emirates", 0x909191, 0xC62B34, .corner),
        .init(.barclays, "EK+", "Emirates Skywards Premium", "emirates premium", 0xB6AB93, 0xC62B34, .corner),
        .init(.barclays, "LH", "Lufthansa Miles & More", "lufthansa/miles more", 0x2F2F2F, 0x8B8987, .waves),
        .init(.barclays, "Breeze", "Breeze Easy", "breeze", 0x1C2F5B, 0xE0567F, .tiles),
        .init(.barclays, "AARP", "AARP Travel Rewards", "aarp", 0xAD0911, 0xE76A6E, .swoosh),
        .init(.barclays, "AARPe", "AARP Essential Rewards", "aarp essential", 0x6A0910, 0xC2454B, .swoosh),
        .init(.barclays, "Carnival", "Carnival", "carnival", 0x275468, 0x8CC4D8, .base),
        .init(.barclays, "Upromise", "Upromise", "upromise", 0x123053, 0x5B93CF, .plain),
        .init(.barclays, "Xbox", "Xbox", "xbox", 0x316D11, 0x8ED35B, .tiles),
    ]

    /// Cards from smaller banks. Their names say enough, whoever reports them.
    private static let other: [CardProduct] = [
        .init(.other, "Apple", "Apple Card", "apple", 0xF2F2F3, 0xC9CBCE, .plain),
        .init(.other, "Bilt", "Bilt", "bilt", 0x141414, 0x6C6C6E, .tiles),
        .init(.other, "RH", "Robinhood Gold", "robinhood", 0xC9A54A, 0xEBD596, .facet),
        .init(.other, "Fidelity", "Fidelity Rewards", "fidelity", 0x2E6B3F, 0x8DBB93, .rays), // no picture
        .init(.other, "SoFi", "SoFi", "sofi", 0x1A2B4C, 0x22B8D6, .tiles), // no picture
        .init(.other, "Target", "Target Circle", "target", 0xCC0000, 0xFFFFFF, .ring), // no picture
        .init(.other, "PayPal", "PayPal Cashback", "paypal", 0x1B3A7A, 0x4FA3E0, .facet), // no picture
        .init(.other, "Venmo", "Venmo", "venmo", 0x3D95CE, 0xBEE0F4, .facet), // no picture
        .init(.other, "BBY", "My Best Buy", "best buy/bestbuy", 0x0A4ABF, 0xFFE000, .corner), // no picture
        .init(.other, "Gemini", "Gemini", "gemini", 0x1A1A1A, 0x7C7C7C, .plain),
        .init(.other, "Brex", "Brex", "brex", 0x1E1A20, 0x565058, .plain),
        .init(.other, "Verizon", "Verizon Visa", "verizon", 0x0E0F11, 0xE0362C, .corner),
        .init(.other, "Walmart", "OnePay CashRewards", "onepay/walmart", 0x0A3355, 0xF2B72B, .corner),
        .init(.other, "AmzStore", "Amazon Store Card", "amazon store", 0xCECECE, 0xE79A3C, .swoosh),
        .init(.other, "Virgin", "Virgin Red", "virgin", 0xD00903, 0xF59A96, .swoosh),
        .init(.other, "CX", "Cathay Pacific", "cathay", 0x054A31, 0x3FA08E, .swoosh),
        .init(.other, "AAA", "AAA Daily Advantage", "aaa daily/aaa", 0x0A2347, 0x4A74B0, .ring),
        .init(.other, "AAAT", "AAA Travel Advantage", "aaa travel", 0x005198, 0x6DB0E4, .ring),
        .init(.other, "LATAM", "LATAM Airlines", "latam", 0x3273AF, 0xD64A6B, .facet),
        .init(.other, "Qatar", "Qatar Airways", "qatar", 0x750144, 0xBE6C97, .base),
        .init(.other, "Avianca", "Avianca LifeMiles", "avianca/lifemiles", 0xCD1921, 0xF08A86, .rays),
        .init(.other, "Amtrak", "Amtrak Guest Rewards", "amtrak", 0x053252, 0x4B87AC, .band),
        .init(.other, "AmtrakP", "Amtrak Guest Rewards Preferred", "amtrak preferred", 0x035884, 0x5FB3CF, .band),
        .init(.other, "BW", "Best Western", "best western", 0x0D2B77, 0xC93545, .corner),
        .init(.other, "Power", "PenFed Power Cash", "power cash", 0x142A48, 0x1FB0B8, .corner),
        .init(.other, "PenFed", "PenFed Platinum", "penfed platinum/penfed", 0x9BAAC1, 0xD3DCE9, .facet),
        .init(.other, "Pathfind", "PenFed Pathfinder", "pathfinder", 0x898B8D, 0xC4C6C7, .facet),
    ]
}

extension Account {
    /// The card this is: the one picked by hand, or the one its name means.
    var product: CardProduct? { CardProduct.with(id: cardKey) ?? CardProduct.find(name: name, institution: institution) }

    /// What to call it where there's only room for a few letters.
    var shortLabel: String { shortName.isEmpty ? automaticShortName : shortName }

    /// What `shortLabel` is until someone types their own.
    var automaticShortName: String { product?.short ?? CardProduct.initials(name: name, institution: institution) }
}
