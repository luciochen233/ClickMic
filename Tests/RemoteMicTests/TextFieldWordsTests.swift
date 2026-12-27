import Testing
@testable import RemoteMic

/// Other apps label their fields in the person's language, and only the label says what a field is for.
@Suite("Labels of text fields")
struct TextFieldWordsTests {
    @Test(arguments: [
        "Password", "API key", "密码", "銀行密碼", "パスワード", "비밀번호", "Contraseña", "Mot de passe",
        "Passwort", "Kennwort", "Senha",
    ])
    func secretFieldsAreNeverForWriting(label: String) {
        #expect(TextFieldWords.isSecret(label))
        #expect(!TextFieldWords.isForWriting(label))
    }

    @Test(arguments: [
        "Message", "输入消息", "輸入訊息", "メッセージを入力", "메시지 입력", "Escribe un mensaje",
        "Écrire un message", "Nachricht eingeben", "Noch einmal versuchen", "Escreva uma mensagem",
    ])
    func messageFieldsAreForWriting(label: String) {
        #expect(!TextFieldWords.isSecret(label))
        #expect(TextFieldWords.isForWriting(label))
    }

    @Test(arguments: ["Search", "搜索", "搜尋", "検索", "검색", "Buscar", "Rechercher", "Suchen", "Pesquisar"])
    func searchFieldsAreNotSecretButNotForWriting(label: String) {
        #expect(!TextFieldWords.isSecret(label))
        #expect(!TextFieldWords.isForWriting(label))
    }

    /// Labels are compared in lowercase, so a word with a capital letter would never be found.
    @Test func allWordsAreLowercase() {
        for word in TextFieldWords.secret + TextFieldWords.notForWriting {
            #expect(word == word.lowercased())
        }
    }
}
