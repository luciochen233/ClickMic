#!/usr/bin/env python3
"""Drives the built helper as ClickMic does.

    helpers/cohere-transcribe/test.py <program>
    helpers/cohere-transcribe/test.py <program> <folder with the model> <folder with WAV files>

Without a model it tries files that are missing or broken, and made-up models of the right shape whose answer is
known. That needs about 4 GB of memory and a few seconds, and says nothing about how well speech is recognized. The
second form also needs the files of one model, with the names from CohereTranscribeCatalog.swift, and the WAV files that
the test of the Qwen3-ASR helper uses.
"""
import array, glob, json, os, random, struct, subprocess, sys, tempfile, time, wave, zipfile

if len(sys.argv) not in (2, 4):
    sys.exit(__doc__)
program = sys.argv[1]


class Helper:
    def __init__(self):
        self.process = subprocess.Popen([program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.id = 0

    def ask(self, op, sound=b"", **fields):
        self.id += 1
        data = json.dumps({"op": op, "id": self.id, **fields}).encode()
        self.process.stdin.write(struct.pack("<II", len(data), len(sound)) + data + sound)
        self.process.stdin.flush()
        answer = json.loads(self.process.stdout.readline())
        assert answer["id"] == self.id, answer
        return answer

    def close(self):
        self.process.stdin.close()
        assert self.process.wait(10) == 0
        return self.process.stderr.read()


failures = 0
def check(name, ok, detail=""):
    global failures
    failures += not ok
    print("PASS" if ok else "FAIL", name, detail)


def files(folder, weights="model.safetensors", **more):
    names = {"tokenizer": "tokenizer.json", "weights": weights, **more}
    return {role: os.path.join(folder, name) for role, name in names.items()}


# A made-up model: every weight is zero, apart from a few that make it write one word and then stop. It finds a second
# word only a little less likely.
WORD, OTHER = 1000, 1001
TABLE = "transf_decoder._decoder.embedding.token_embedding.weight"
# The last token of the prompt, for a language that the model finds by itself, then the two words and the end.
ROWS = {21: (1.0, 0.0), WORD: (2.0, 1.0), OTHER: (1.9375, 1.0), 3: (1.5, 3.0)}

def tensors(w=768):
    """Name and shape of every tensor that the runtime reads. The large model has a width of 1280."""
    dec = 1024
    for i in (0, 2, 5):
        yield f"encoder.pre_encode.conv.{i}.weight", (256, 1, 3, 3)
        yield f"encoder.pre_encode.conv.{i}.bias", (256,)
    for i in (3, 6):
        yield f"encoder.pre_encode.conv.{i}.weight", (256, 256, 1, 1)
        yield f"encoder.pre_encode.conv.{i}.bias", (256,)
    yield "encoder.pre_encode.out.weight", (w, 4096)
    yield "encoder.pre_encode.out.bias", (w,)
    yield "encoder.final_norm.weight", (w,)
    for i in range(24 if w == 768 else 48):
        base = f"encoder.layers.{i}"
        for j in (1, 2):
            for name, out, into in (("gate_proj", 3 * w, w), ("up_proj", 3 * w, w), ("down_proj", w, 3 * w)):
                yield f"{base}.feed_forward{j}.{name}.weight", (out, into)
                yield f"{base}.feed_forward{j}.{name}.bias", (out,)
            yield f"{base}.norm_feed_forward{j}.weight", (w,)
        for name in ("linear_q", "linear_k", "linear_v", "linear_out"):
            yield f"{base}.self_attn.{name}.weight", (w, w)
        yield f"{base}.self_attn.linear_out.bias", (w,)
        yield f"{base}.self_attn.q_norm.weight", (w // 8,)
        yield f"{base}.self_attn.k_norm.weight", (w // 8,)
        yield f"{base}.norm_self_att.weight", (w,)
        yield f"{base}.norm_conv.weight", (w,)
        yield f"{base}.conv.pointwise_conv1.weight", (2 * w, w, 1)
        yield f"{base}.conv.pointwise_conv1.bias", (2 * w,)
        yield f"{base}.conv.pointwise_conv2.weight", (w, w, 1)
        yield f"{base}.conv.pointwise_conv2.bias", (w,)
        yield f"{base}.conv.depthwise_conv.weight", (w, 1, 9)
        for name in ("depthwise_conv.bias", "batch_norm.running_mean", "batch_norm.running_var",
                     "batch_norm.weight", "batch_norm.bias"):
            yield f"{base}.conv.{name}", (w,)
    decoder = "transf_decoder._decoder"
    yield f"{decoder}.encoder_bridge.weight", (dec, w)
    yield f"{decoder}.embedding.token_embedding.weight", (16384, dec)
    yield f"{decoder}.final_norm.weight", (dec,)
    for i in range(4 if w == 768 else 8):
        base = f"{decoder}.layers.{i}"
        for attention, keys, norm in (("self_attention", 512, "self_norm"), ("cross_attention", dec, "cross_norm")):
            yield f"{base}.{attention}.q_proj.weight", (dec, dec)
            yield f"{base}.{attention}.k_proj.weight", (keys, dec)
            yield f"{base}.{attention}.v_proj.weight", (keys, dec)
            yield f"{base}.{attention}.o_proj.weight", (dec, dec)
            yield f"{base}.{attention}.q_norm.weight", (128,)
            yield f"{base}.{attention}.k_norm.weight", (128,)
            yield f"{base}.{norm}.weight", (dec,)
        yield f"{base}.ffn.gate_proj.weight", (3 * dec, dec)
        yield f"{base}.ffn.up_proj.weight", (3 * dec, dec)
        yield f"{base}.ffn.down_proj.weight", (dec, 3 * dec)
        yield f"{base}.ffn_norm.weight", (dec,)


def tokenizer(folder):
    words = {13764: "▁", 3: "<|endoftext|>", 221: "<|verbatim|>", 222: "<|clean|>", WORD: "▁开会", OTHER: "▁开惠"}
    vocab = {words.get(i, f"<{i}>"): i for i in range(16384)}
    with open(os.path.join(folder, "tokenizer.json"), "w") as file:
        json.dump({"model": {"vocab": vocab, "merges": [["▁", "开"], ["▁开", "惠"]]}}, file)


def weights(folder, change=lambda header: None, length=None):
    header, end = {}, 0
    for name, shape in tensors():
        size = 2
        for side in shape:
            size *= side
        header[name] = {"dtype": "BF16", "shape": list(shape), "data_offsets": [end, end + size]}
        end += size
    change(header)
    text = json.dumps(header).encode()
    text += b" " * (len(text) % 2)
    data = 8 + len(text)

    def bf16(value):
        return struct.pack("<f", value)[2:]

    with open(os.path.join(folder, "model.safetensors"), "wb") as file:
        file.write(struct.pack("<Q", len(text)) + text)
        # Zeros take no room on the disk.
        file.truncate(data + end if length is None else length)
        if length is not None:
            return

        def put(name, index, values):
            if name not in header:
                return
            file.seek(data + header[name]["data_offsets"][0] + 2 * index)
            file.write(b"".join(map(bf16, values)))

        put("transf_decoder._decoder.final_norm.weight", 0, [1.0] * 1024)
        for token, values in ROWS.items():
            put(TABLE, token * 1024, values)


def packed_row(kind, values):
    """The beginning of a row whose other numbers are zero, as GGUF packs it."""
    step = 0.0625
    numbers = [round(value / step) for value in values]
    if kind == 8:
        return struct.pack("<e", step) + bytes(numbers)
    # Q5_K: 8 groups of 32 numbers with 5 bits each. Only the first group is used, and its scale can be up to 63.
    scale = max(1, -(-max(numbers) // 31))
    numbers = [number // scale for number in numbers]
    high = bytes(number >> 4 for number in numbers).ljust(32, b"\0")
    low = bytes(number & 15 for number in numbers).ljust(128, b"\0")
    return struct.pack("<ee", step, 0) + bytes([scale]).ljust(12, b"\0") + high + low


def gguf(folder, kind, width=768, change=lambda table: None, version=3, length=None):
    """The same model as a GGUF file: matrices as Q8_0 (8) or Q5_K (13), everything else as F32 (0)."""
    def size(shape, kind):
        count = 1
        for side in shape:
            count *= side
        return {0: count * 4, 1: count * 2, 8: count // 32 * 34, 13: count // 256 * 176}[kind]

    table, end = {}, 0
    for name, shape in tensors(width):
        type = kind if len(shape) == 2 else 0
        table[name] = [list(shape), type, end]
        end += (size(shape, type) + 31) // 32 * 32
    change(table)

    def text(value):
        return struct.pack("<Q", len(value)) + value.encode()

    head = b"GGUF" + struct.pack("<IQQ", version, len(table), 2)
    head += text("general.name") + struct.pack("<I", 8) + text("made up")
    head += text("some.list") + struct.pack("<IIQ", 9, 8, 2) + text("a") + text("b")
    for name, (shape, type, offset) in table.items():
        # The innermost side comes first.
        head += text(name) + struct.pack(f"<I{len(shape)}Q", len(shape), *reversed(shape)) + struct.pack("<IQ", type, offset)
    head += bytes(-len(head) % 32)
    with open(os.path.join(folder, "model.gguf"), "wb") as file:
        file.write(head)
        file.truncate(len(head) + end if length is None else length)
        if length is not None or TABLE not in table:
            return
        file.seek(len(head) + table["transf_decoder._decoder.final_norm.weight"][2])
        file.write(struct.pack("<1024f", *[1.0] * 1024))
        for token, values in ROWS.items():
            file.seek(len(head) + table[TABLE][2] + token * size((1024,), kind))
            file.write(packed_row(kind, values))


def add_on(folder, compression=zipfile.ZIP_STORED, missing=0):
    """The add-on for a list of words with only zeros, which change nothing."""
    dec, keys, rank = 1024, 512, 32
    sizes = [dec]
    for _ in range(8):
        for out, into in ([(dec, dec), (keys, dec), (keys, dec)] + [(dec, dec)] * 5
                          + [(3 * dec, dec), (3 * dec, dec), (dec, 3 * dec)]):
            sizes += [rank * into, rank * out]
    with zipfile.ZipFile(os.path.join(folder, "weights.pt"), "w", compression) as file:
        file.writestr("weights/data.pkl", b"never read")
        for number, size in enumerate(sizes[:len(sizes) - missing]):
            file.writestr(f"weights/data/{number}", bytes(size * 4))


def noise(seconds):
    random.seed(1)
    return array.array("h", (random.randint(-3000, 3000) for _ in range(int(16000 * seconds)))).tobytes()


helper = Helper()
hello = helper.ask("hello")
check("hello", hello["engine"] == "cohere-transcribe" and hello["protocol"] == 1)
check("unknown op", helper.ask("live.start")["error"] == "unknown_op")
check("no model yet", helper.ask("transcribe", model="cohere", language="en")["error"] == "unknown_model")
check("no files", helper.ask("load", model="cohere")["error"] == "bad_request")
check("one file only", helper.ask("load", model="cohere", files={"weights": "/nowhere/model.safetensors"})["error"] == "bad_request")
check("missing folder", helper.ask("load", model="cohere", files=files("/nowhere"))["error"] == "load_failed")

with tempfile.TemporaryDirectory() as folder:
    def refused(name, *weights, **more):
        # Files with the names of a model that is loaded would not be read again.
        helper.ask("unload", model="cohere")
        check(name, helper.ask("load", model="cohere", files=files(folder, *weights, **more))["error"] == "load_failed")

    refused("empty folder")
    with open(os.path.join(folder, "tokenizer.json"), "w") as file:
        file.write('{"model": {"vocab": {"a": 99999999}}}')
    weights(folder, length=4096)
    refused("broken tokenizer")
    tokenizer(folder)
    refused("weights that end too early")
    weights(folder, change=lambda header: header["encoder.final_norm.weight"].update(shape=[767]))
    refused("a tensor of the wrong shape")
    weights(folder, change=lambda header: header.pop("transf_decoder._decoder.final_norm.weight"))
    refused("a tensor that is missing")
    with open(os.path.join(folder, "model.safetensors"), "wb") as file:
        file.write(struct.pack("<Q", 1 << 62) + b"not a header")
    refused("a header longer than the file")

    weights(folder)
    start = time.time()
    check("load a made-up model", helper.ask("load", model="cohere", files=files(folder))["ok"],
          f"{time.time() - start:.2f} s")
    check("load it again", helper.ask("load", model="cohere", files=files(folder))["ok"])
    check("unknown language", helper.ask("transcribe", model="cohere", language="xx")["error"] == "unknown_language")

    def made_up(sound, language="en", **fields):
        answer = helper.ask("transcribe", sound, model="cohere", language=language, **fields)
        assert answer["ok"], answer
        return answer["text"]

    check("made-up word", made_up(noise(2)) == "开会")
    check("an own word that nobody said", made_up(noise(2), hotWords=["ClickMic"]) == "开会")
    check("an own word that is nearly as likely", made_up(noise(2), hotWords=["ClickMic", "开惠"]) == "开惠")
    check("without it again", made_up(noise(2)) == "开会")
    check("Traditional Chinese", made_up(noise(2), "zh-Hant") == "開會")
    check("long sound in two parts", made_up(noise(40)) == "开会开会")
    check("a tenth of a second", made_up(noise(0.1)) == "开会")
    check("an odd byte", made_up(noise(1)[:-1]) == "开会")
    check("silence", made_up(bytes(64000)) == "")
    check("nothing", made_up(b"") == "")

    gguf(folder, 8, length=4096)
    refused("GGUF that ends too early", "model.gguf")
    gguf(folder, 8, version=2)
    refused("GGUF of another version", "model.gguf")
    gguf(folder, 8, change=lambda table: table[TABLE].__setitem__(0, [16384, 512]))
    refused("GGUF with a wrong shape", "model.gguf")
    gguf(folder, 8, change=lambda table: table[TABLE].__setitem__(1, 1))
    refused("GGUF with numbers of another kind", "model.gguf")
    gguf(folder, 8, change=lambda table: table[TABLE].__setitem__(2, 1 << 40))
    refused("GGUF with a tensor outside of the file", "model.gguf")
    gguf(folder, 8, change=lambda table: table[TABLE].__setitem__(2, 8))
    refused("GGUF with a tensor at a crooked place", "model.gguf")
    gguf(folder, 8, change=lambda table: table.pop(TABLE))
    refused("GGUF with a missing tensor", "model.gguf")

    def works(name, **more):
        helper.ask("unload", model="cohere")
        start = time.time()
        check(f"load {name}", helper.ask("load", model="cohere", files=files(folder, "model.gguf", **more))["ok"],
              f"{time.time() - start:.2f} s")
        check(f"{name}: made-up word", made_up(noise(2)) == "开会")
        check(f"{name}: own word", made_up(noise(2), hotWords=["开惠"]) == "开惠")

    gguf(folder, 8)
    works("8 bits")
    add_on(folder)
    refused("the add-on with the small model", "model.gguf", words="weights.pt")
    gguf(folder, 13)
    works("5 bits")
    gguf(folder, 13, width=1280)
    works("the large model")
    works("the large model with the add-on", words="weights.pt")
    add_on(folder, missing=1)
    refused("an add-on with a missing part", "model.gguf", words="weights.pt")
    add_on(folder, compression=zipfile.ZIP_DEFLATED)
    refused("a compressed add-on", "model.gguf", words="weights.pt")
    with open(os.path.join(folder, "weights.pt"), "wb") as file:
        file.write(b"not an archive, but long enough")
    refused("an add-on that is something else", "model.gguf", words="weights.pt")

    works("the large model after all that")
    check("unload", helper.ask("unload", model="cohere")["ok"])
    check("after unload", helper.ask("transcribe", model="cohere", language="en")["error"] == "unknown_model")
    check("no folder names on standard error", folder.encode() not in helper.close())

broken = Helper()
broken.process.stdin.write(struct.pack("<II", 1 << 30, 0))
broken.process.stdin.flush()
check("a frame that is too long", broken.process.wait(10) == 2)

if len(sys.argv) == 4:
    model, sounds = sys.argv[2:4]

    def wav(name):
        with wave.open(os.path.join(sounds, name + ".wav")) as file:
            assert (file.getframerate(), file.getnchannels(), file.getsampwidth()) == (16000, 1, 2)
            return file.readframes(file.getnframes())

    helper = Helper()
    start = time.time()
    weights = os.path.basename(glob.glob(os.path.join(model, "*.gguf"))[0])
    more = {"words": "weights.pt"} if os.path.exists(os.path.join(model, "weights.pt")) else {}
    check("load the model", helper.ask("load", model="cohere", files=files(model, weights, **more))["ok"],
          f"{time.time() - start:.2f} s")

    def text(name, language="en", sound=None, **fields):
        sound = wav(name) if sound is None else sound
        start = time.time()
        answer = helper.ask("transcribe", sound, model="cohere", language=language, **fields)
        assert answer["ok"], answer
        print(f"     {name}: {len(sound) / 32000:.1f} s of sound in {time.time() - start:.2f} s: {answer['text']}")
        return answer["text"]

    check("English", "release plan" in text("en1"))
    check("Chinese", "发布计划" in text("zh1", "zh-Hans"))
    check("Traditional Chinese", "開個會" in text("tw1", "zh-Hant"))
    check("Japanese", "会議" in text("ja1", "ja"))
    check("Japanese next to Traditional Chinese", "会議" in text("ja1", "zh-Hant"))
    check("silence", text("silence", "zh-Hans") == "")
    words = ["ClickMic", "Kubernetes", "Nguyen", "Obsidian", "巧麦"]
    check("own words that nobody said", text("en1") == text("en1", hotWords=words))
    check("silence with own words", text("silence", hotWords=words) == "")
    # What it makes of these is to be read, not checked: the model is not good at several languages in one sentence.
    text("mix1", "zh-Hans")
    text("noise")
    text("a tenth of a second", sound=wav("en1")[:3200])
    check("quiet on standard error", b"release plan" not in helper.close())

sys.exit(1 if failures else 0)
