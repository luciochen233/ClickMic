import Foundation

/// The model Qwen3-ASR 0.6B: slower and with a much bigger download than TinyASR, but it makes fewer mistakes, above
/// all with several languages in one sentence. Pinned to one version by its checksums.
public enum Qwen3ASRCatalog {
    static let revision = "5eb144179a02acc5e5ba31e748d22b0cf3e303b0"

    /// One model has all languages.
    public static let pack = ModelPack(id: "qwen3-asr-0.6b", files: [
        file("config.json", 6_193, "76d3ae4601ce939830b2517f4a6cadb86cc51316c3900af6b020b051c21a478c"),
        file("vocab.json", 2_776_833, "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
        file("merges.txt", 1_671_853, "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5"),
        file("model.safetensors", 1_876_091_704, "79d6cbd4c98c7bbffe9db2edac07f56cd6637d0d5944b27f6c2b8353840323ea"),
    ])

    private static func file(_ name: String, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(
            name: name,
            sources: [URL(string: "https://huggingface.co/Qwen/Qwen3-ASR-0.6B/resolve/\(revision)/\(name)")!],
            compression: .none, downloadBytes: bytes, bytes: bytes, sha256: sha256)
    }
}
