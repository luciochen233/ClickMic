import Foundation

/// The two models of Cohere Transcribe 2, with smaller numbers than Cohere's own files. Nano has 8 bits for each and
/// writes the same text as with 16. The large model has 5 bits. Pinned to one version by their checksums.
public enum CohereTranscribeCatalog {
    /// Each model has all languages.
    public static let nano = ModelPack(id: "cohere-transcribe-2.0-nano", files: [
        tokenizer,
        file(
            "cohere-transcribe-2-nano-q8_0.gguf", 504_498_240,
            "190d17c4cc5eb57cea55d4b8dae41ec1c033c6f7e8a7bd1efcd526d0cc4e9037",
            from: "cstr/cohere-transcribe-2.0-nano-GGUF/resolve/e6ea048e799a67d0d41085ccb48d72f34a6aaecb"),
    ])

    /// It makes fewer mistakes, but is three times the size.
    public static let large = ModelPack(id: "cohere-transcribe-2.0", files: [
        tokenizer,
        file(
            "cohere-transcribe-2-q5_k.gguf", 1_517_371_360,
            "f13ebce25f139a2cff7055b185a54238bc63f47f849ca41cedc5592a9761bb41",
            from: "cstr/cohere-transcribe-2.0-GGUF/resolve/22225efed010d41d55c7b6e188111088fab07be4"),
        // Lets the model read a list of the person's own words, in English. By Diarize.
        file(
            "weights.pt", 28_376_770, "e1b22e6c2bd59a56515c4ed2a7914f0416cbcd418d463e7bb98824c4ac22116a",
            from: "diarize-io/cohere-transcribe-2.0-context-lora/resolve/6fe5dcfca1769f6be9ade84d7d0577d6f46d083e"),
    ])

    /// What the helper calls a file.
    static func role(of file: ModelFile) -> String {
        switch file.name {
        case "tokenizer.json": "tokenizer"
        case "weights.pt": "words"
        default: "weights"
        }
    }

    /// Both models have the same one.
    private static let tokenizer = file(
        "tokenizer.json", 1_816_684, "e1d0e811976d86979b8d4320d26b52c626b45588b1d9bb39846613bdb054fee5",
        from: "CohereLabs/cohere-transcribe-2.0-nano/resolve/d99838e261282b5198596c33d7a106ca66230ff0")

    private static func file(_ name: String, _ bytes: Int64, _ sha256: String, from folder: String) -> ModelFile {
        ModelFile(
            name: name, sources: [URL(string: "https://huggingface.co/\(folder)/\(name)")!],
            compression: .none, downloadBytes: bytes, bytes: bytes, sha256: sha256)
    }
}
