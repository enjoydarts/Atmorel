import Foundation

struct ForecastOffice: Identifiable, Hashable, Sendable {
    var code: String
    var name: String
    var group: String
    var id: String { code }
}

enum OfficeResolution: Equatable, Sendable {
    case unique(ForecastOffice)
    case choose([ForecastOffice])
    case outsideJapan
}

enum RegionCatalog {
    static let offices: [ForecastOffice] = [
        office("011000", "宗谷地方", "北海道"),
        office("012000", "上川・留萌地方", "北海道"),
        office("013000", "網走・北見・紋別地方", "北海道"),
        office("014030", "十勝地方", "北海道"),
        office("014100", "釧路・根室地方", "北海道"),
        office("015000", "胆振・日高地方", "北海道"),
        office("016000", "石狩・空知・後志地方", "北海道"),
        office("017000", "渡島・檜山地方", "北海道"),
        office("020000", "青森県", "東北"),
        office("030000", "岩手県", "東北"),
        office("040000", "宮城県", "東北"),
        office("050000", "秋田県", "東北"),
        office("060000", "山形県", "東北"),
        office("070000", "福島県", "東北"),
        office("080000", "茨城県", "関東甲信"),
        office("090000", "栃木県", "関東甲信"),
        office("100000", "群馬県", "関東甲信"),
        office("110000", "埼玉県", "関東甲信"),
        office("120000", "千葉県", "関東甲信"),
        office("130000", "東京都", "関東甲信"),
        office("140000", "神奈川県", "関東甲信"),
        office("190000", "山梨県", "関東甲信"),
        office("200000", "長野県", "関東甲信"),
        office("210000", "岐阜県", "東海"),
        office("220000", "静岡県", "東海"),
        office("230000", "愛知県", "東海"),
        office("240000", "三重県", "東海"),
        office("150000", "新潟県", "北陸"),
        office("160000", "富山県", "北陸"),
        office("170000", "石川県", "北陸"),
        office("180000", "福井県", "北陸"),
        office("250000", "滋賀県", "近畿"),
        office("260000", "京都府", "近畿"),
        office("270000", "大阪府", "近畿"),
        office("280000", "兵庫県", "近畿"),
        office("290000", "奈良県", "近畿"),
        office("300000", "和歌山県", "近畿"),
        office("310000", "鳥取県", "中国"),
        office("320000", "島根県", "中国"),
        office("330000", "岡山県", "中国"),
        office("340000", "広島県", "中国"),
        office("350000", "山口県", "九州北部"),
        office("360000", "徳島県", "四国"),
        office("370000", "香川県", "四国"),
        office("380000", "愛媛県", "四国"),
        office("390000", "高知県", "四国"),
        office("400000", "福岡県", "九州北部"),
        office("410000", "佐賀県", "九州北部"),
        office("420000", "長崎県", "九州北部"),
        office("430000", "熊本県", "九州北部"),
        office("440000", "大分県", "九州北部"),
        office("450000", "宮崎県", "九州南部"),
        office("460100", "鹿児島県（奄美地方除く）", "九州南部"),
        office("460040", "奄美地方", "九州南部"),
        office("471000", "沖縄本島地方", "沖縄"),
        office("472000", "大東島地方", "沖縄"),
        office("473000", "宮古島地方", "沖縄"),
        office("474000", "八重山地方", "沖縄")
    ]

    static let japanesePrefectures = [
        "北海道", "青森県", "岩手県", "宮城県", "秋田県", "山形県", "福島県",
        "茨城県", "栃木県", "群馬県", "埼玉県", "千葉県", "東京都", "神奈川県",
        "新潟県", "富山県", "石川県", "福井県", "山梨県", "長野県", "岐阜県",
        "静岡県", "愛知県", "三重県", "滋賀県", "京都府", "大阪府", "兵庫県",
        "奈良県", "和歌山県", "鳥取県", "島根県", "岡山県", "広島県", "山口県",
        "徳島県", "香川県", "愛媛県", "高知県", "福岡県", "佐賀県", "長崎県",
        "熊本県", "大分県", "宮崎県", "鹿児島県", "沖縄県"
    ]

    static func office(code: String) -> ForecastOffice? {
        offices.first { $0.code == code }
    }

    static func resolve(administrativeArea: String, locality: String, subLocality: String, countryCode: String) -> OfficeResolution {
        let area = normalize(administrativeArea)
        let local = locality + subLocality
        let country = countryCode.uppercased()
        let japan = country == "JP" || country == "JPN" || japanesePrefectures.contains(area) || area == "Hokkaido" || area == "Tokyo" || area == "Osaka" || area == "Kyoto" || area == "Okinawa"
        guard japan || !area.isEmpty && lookup(area) != nil || grouped(area) != nil else {
            return country == "JP" || country == "JPN" ? .choose(offices) : .outsideJapan
        }
        if let group = grouped(area) {
            if let code = hint(local), let match = group.first(where: { $0.code == code }) {
                return .unique(match)
            }
            return .choose(group)
        }
        if let code = lookup(area), let match = office(code: code) {
            return .unique(match)
        }
        if japan { return .choose(offices) }
        return .outsideJapan
    }

    private static func office(_ code: String, _ name: String, _ group: String) -> ForecastOffice {
        ForecastOffice(code: code, name: name, group: group)
    }

    private static func normalize(_ name: String) -> String {
        name.replacingOccurrences(of: " Prefecture", with: "")
            .replacingOccurrences(of: " Metropolis", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func grouped(_ area: String) -> [ForecastOffice]? {
        switch area {
        case "北海道", "Hokkaido":
            return offices.filter { $0.group == "北海道" }
        case "鹿児島県", "Kagoshima":
            return offices.filter { $0.code == "460100" || $0.code == "460040" }
        case "沖縄県", "Okinawa":
            return offices.filter { $0.group == "沖縄" }
        default:
            return nil
        }
    }

    private static func lookup(_ area: String) -> String? {
        let table = [
            "青森県": "020000", "Aomori": "020000",
            "岩手県": "030000", "Iwate": "030000",
            "宮城県": "040000", "Miyagi": "040000",
            "秋田県": "050000", "Akita": "050000",
            "山形県": "060000", "Yamagata": "060000",
            "福島県": "070000", "Fukushima": "070000",
            "茨城県": "080000", "Ibaraki": "080000",
            "栃木県": "090000", "Tochigi": "090000",
            "群馬県": "100000", "Gunma": "100000",
            "埼玉県": "110000", "Saitama": "110000",
            "千葉県": "120000", "Chiba": "120000",
            "東京都": "130000", "Tokyo": "130000",
            "神奈川県": "140000", "Kanagawa": "140000",
            "新潟県": "150000", "Niigata": "150000",
            "富山県": "160000", "Toyama": "160000",
            "石川県": "170000", "Ishikawa": "170000",
            "福井県": "180000", "Fukui": "180000",
            "山梨県": "190000", "Yamanashi": "190000",
            "長野県": "200000", "Nagano": "200000",
            "岐阜県": "210000", "Gifu": "210000",
            "静岡県": "220000", "Shizuoka": "220000",
            "愛知県": "230000", "Aichi": "230000",
            "三重県": "240000", "Mie": "240000",
            "滋賀県": "250000", "Shiga": "250000",
            "京都府": "260000", "Kyoto": "260000",
            "大阪府": "270000", "Osaka": "270000",
            "兵庫県": "280000", "Hyogo": "280000",
            "奈良県": "290000", "Nara": "290000",
            "和歌山県": "300000", "Wakayama": "300000",
            "鳥取県": "310000", "Tottori": "310000",
            "島根県": "320000", "Shimane": "320000",
            "岡山県": "330000", "Okayama": "330000",
            "広島県": "340000", "Hiroshima": "340000",
            "山口県": "350000", "Yamaguchi": "350000",
            "徳島県": "360000", "Tokushima": "360000",
            "香川県": "370000", "Kagawa": "370000",
            "愛媛県": "380000", "Ehime": "380000",
            "高知県": "390000", "Kochi": "390000",
            "福岡県": "400000", "Fukuoka": "400000",
            "佐賀県": "410000", "Saga": "410000",
            "長崎県": "420000", "Nagasaki": "420000",
            "熊本県": "430000", "Kumamoto": "430000",
            "大分県": "440000", "Oita": "440000",
            "宮崎県": "450000", "Miyazaki": "450000"
        ]
        return table[area]
    }

    private static func hint(_ text: String) -> String? {
        let rules: [(String, String)] = [
            ("稚内", "011000"), ("宗谷", "011000"),
            ("旭川", "012000"), ("留萌", "012000"), ("名寄", "012000"), ("富良野", "012000"),
            ("網走", "013000"), ("北見", "013000"), ("紋別", "013000"),
            ("帯広", "014030"), ("十勝", "014030"),
            ("釧路", "014100"), ("根室", "014100"),
            ("室蘭", "015000"), ("苫小牧", "015000"), ("浦河", "015000"),
            ("札幌", "016000"), ("小樽", "016000"), ("岩見沢", "016000"), ("俱知安", "016000"),
            ("函館", "017000"), ("江差", "017000"),
            ("奄美", "460040"), ("名瀬", "460040"), ("徳之島", "460040"), ("沖永良部", "460040"), ("与論", "460040"), ("喜界", "460040"),
            ("鹿児島", "460100"),
            ("石垣", "474000"), ("西表", "474000"), ("与那国", "474000"), ("竹富", "474000"),
            ("宮古", "473000"), ("多良間", "473000"),
            ("南大東", "472000"), ("北大東", "472000"),
            ("那覇", "471000"), ("名護", "471000"), ("うるま", "471000"), ("浦添", "471000"), ("宜野湾", "471000"), ("久米島", "471000")
        ]
        return rules.first { text.contains($0.0) }?.1
    }
}
