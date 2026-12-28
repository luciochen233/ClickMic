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
        file("silero_vad.onnx", 1_936_861, 2_204_103,
             "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31"),
        file("tinylid.bin", 3_878_012, 4_443_098,
             "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc"),
    ])

    private static let latin = pack(
        "en-es-it-pt", 32_201_841, 36_923_569, "93d31b5893148bc52012611ad0075fd84d1b51eee5b32bac8fca39fa1c8afdf3")
    private static let frenchGerman = pack(
        "fr-de", 32_274_593, 37_013_290, "18d414e8063fc51930fde88790432d1072043f8a23962c494371471d3cdbb4dc")
    private static let japanese = pack(
        "ja", 38_764_152, 43_302_166, "a26b9d0a81371d26fd8bb53feff6488051496d9843da86a74f5838dc560b6da8")
    private static let korean = pack(
        "ko", 37_771_646, 42_241_406, "e35c44fd5da9f41daed7a7a2f18ef5cf3c00946a828de698258a28dce367dc4b")
    private static let chinese = pack(
        "zh", 37_248_441, 49_852_403, "77e634e6b16298862169df056b9f279dc9d4fd13f982eccc4f690c86a35e1bdd")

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

    /// Everything a language needs, for a `ModelPackInstaller`.
    public static func packs(for language: SpeechLanguage) -> [ModelPack] {
        pack(for: language).map { [common, $0] } ?? []
    }

    /// The model's own name for a language.
    public static func modelCode(for language: SpeechLanguage) -> String {
        language == .brazilianPortuguese ? "pt" : language.rawValue
    }

    private static func pack(_ name: String, _ download: Int64, _ bytes: Int64, _ sha256: String) -> ModelPack {
        ModelPack(id: "tinyasr-\(name)", files: [file("\(name).tzf", download, bytes, sha256)])
    }

    private static func file(_ name: String, _ download: Int64, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(
            name: name,
            sources: [
                "https://raw.githubusercontent.com/dkaraush/tinyasr/\(revision)/models/\(name).gz",
                "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(mirrorRevision)/models/\(name).gz",
            ].compactMap { URL(string: $0) },
            compression: .gzip, downloadBytes: download, bytes: bytes, sha256: sha256
        )
    }
}
