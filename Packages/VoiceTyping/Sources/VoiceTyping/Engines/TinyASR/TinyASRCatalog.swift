import Foundation

/// The TinyASR models ClickMic uses: the languages that both have. Pinned to one version by their checksums.
public enum TinyASRCatalog {
    static let revision = "39021c5372df3d311c9968583c60331e03ab097b"
    static let mirrorRevision = "7a22af6ecb5b28aab96afb92be6b528b079a4d7d"

    public static let languages: [SpeechLanguage] = [
        .english, .german, .spanish, .french, .brazilianPortuguese, .japanese, .korean,
        .simplifiedChinese, .traditionalChinese,
    ]

    /// The speech detector and the language detector, which every language needs.
    public static let common = ModelPack(id: "tinyasr-common", files: [
        file("silero_vad.onnx", 1_936_861, "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"),
        file("tinylid.bin", 3_878_012, "3c5a84e8ef21c8245f07a9fe1f3ea2c0bf1366b2a2db7ecc26668d491ecf8e79"),
    ])

    private static let latin = pack(
        "en-es-it-pt", 32_201_841, "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20")
    private static let frenchGerman = pack(
        "fr-de", 32_274_593, "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226")
    private static let japanese = pack(
        "ja", 38_764_152, "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7")
    private static let korean = pack(
        "ko", 37_771_646, "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0")
    private static let chinese = pack(
        "zh", 37_248_441, "5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea")

    /// The pack with the recognizer for a language. Its only file is the `.tzf` model.
    public static func pack(for language: SpeechLanguage) -> ModelPack? {
        switch language {
        case .english, .spanish, .brazilianPortuguese: latin
        case .french, .german: frenchGerman
        case .japanese: japanese
        case .korean: korean
        case .simplifiedChinese, .traditionalChinese: chinese
        default: nil
        }
    }

    /// The model's own name for a language.
    public static func modelCode(for language: SpeechLanguage) -> String {
        language == .brazilianPortuguese ? "pt" : language.rawValue
    }

    private static func pack(_ name: String, _ bytes: Int64, _ sha256: String) -> ModelPack {
        ModelPack(id: "tinyasr-\(name)", files: [file("\(name).tzf", bytes, sha256)])
    }

    private static func file(_ name: String, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(
            name: name,
            sources: [
                "https://raw.githubusercontent.com/dkaraush/tinyasr/\(revision)/models/\(name).gz",
                "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(mirrorRevision)/models/\(name).gz",
            ].compactMap { URL(string: $0) },
            compression: .gzip, downloadBytes: bytes, downloadSHA256: sha256
        )
    }
}
