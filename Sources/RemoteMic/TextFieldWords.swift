import Foundation

/// Words other apps use to label their text fields, in every language ClickMic is translated to.
/// macOS gives no reliable mark for these fields, so the label decides. All words are lowercase
/// and match anywhere in a label; leave out words that are part of common other words, or put
/// a space in front so that they only match at the start of a word (“ suche”, not “versuchen”).
enum TextFieldWords {
    /// Fields that hold secrets. ClickMic never dictates into them or keeps their text.
    static let secret = [
        "password", "passcode", "secret", "api key", "apikey", "token", "credit card",
        "密码", "口令", "密钥", "令牌", "银行卡", "信用卡",
        "密碼", "通行碼", "金鑰", "權杖",
        "パスワード", "パスコード", "暗証番号", "クレジットカード",
        "비밀번호", "암호", "신용카드",
        "contraseña", "tarjeta de crédito",
        "mot de passe", "carte bancaire", "carte de crédit",
        "passwort", "kennwort", "kreditkarte",
        "senha", "cartão de crédito",
    ]

    /// Fields for finding or setting something, not for writing.
    static let notForWriting = [
        "search", "find", "filter", "address bar", "settings", "preferences", "command palette",
        "搜索", "查找", "筛选", "设置", "偏好",
        "搜尋", "尋找", "篩選", "設定",
        "検索", "검색", "buscar", "recherche", "durchsuchen", " suche", "pesquisar",
    ]

    static func isSecret(_ label: String) -> Bool {
        let label = " " + label.lowercased()
        return secret.contains(where: label.contains)
    }

    static func isForWriting(_ label: String) -> Bool {
        let label = " " + label.lowercased()
        return !(secret + notForWriting).contains(where: label.contains)
    }
}
