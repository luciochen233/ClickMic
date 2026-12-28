#!/usr/bin/env python3
"""Drives the built helper as ClickMic does.

    helpers/qwen3-asr/test.py <program> <folder with the model> <folder with WAV files>
"""
import array, json, os, struct, subprocess, sys, time, wave

program, model, sounds = sys.argv[1:4]
FILES = {"config": "config.json", "vocab": "vocab.json", "merges": "merges.txt", "weights": "model.safetensors"}


class Helper:
    def __init__(self):
        self.process = subprocess.Popen([program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.id = 0

    def send(self, op, sound=b"", **fields):
        self.id += 1
        data = json.dumps({"op": op, "id": self.id, **fields}).encode()
        self.process.stdin.write(struct.pack("<II", len(data), len(sound)) + data + sound)
        self.process.stdin.flush()
        return self.id

    def ask(self, op, sound=b"", **fields):
        wanted = self.send(op, sound, **fields)
        answer = json.loads(self.process.stdout.readline())
        assert answer["id"] == wanted, answer
        return answer

    def close(self):
        self.process.stdin.close()
        assert self.process.wait(10) == 0
        return self.process.stderr.read()


def wav(name):
    with wave.open(os.path.join(sounds, name + ".wav")) as file:
        assert (file.getframerate(), file.getnchannels(), file.getsampwidth()) == (16000, 1, 2)
        return file.readframes(file.getnframes())


failures = 0
def check(name, ok, detail=""):
    global failures
    failures += not ok
    print("PASS" if ok else "FAIL", name, detail)


helper = Helper()
check("hello", helper.ask("hello")["engine"] == "qwen3-asr")
check("unknown op", helper.ask("live.start")["error"] == "unknown_op")
check("no model yet", helper.ask("transcribe", model="qwen", language="en")["error"] == "unknown_model")
check("missing files", helper.ask("load", model="qwen", files={"vocab": "/nowhere/vocab.json"})["error"] == "bad_request")
nowhere = {role: "/nowhere/" + name for role, name in FILES.items()}
check("wrong folder", helper.ask("load", model="qwen", files=nowhere)["error"] == "load_failed")
files = {role: os.path.join(model, name) for role, name in FILES.items()}
start = time.time()
check("load", helper.ask("load", model="qwen", files=files, threads=6)["ok"], f"{time.time() - start:.2f} s")
check("unknown language", helper.ask("transcribe", model="qwen", language="xx")["error"] == "unknown_language")


def text(name, language="en", words=(), sound=None):
    sound = wav(name) if sound is None else sound
    start = time.time()
    answer = helper.ask("transcribe", sound, model="qwen", language=language, hotWords=list(words))
    assert answer["ok"], answer
    print(f"     {name}: {len(sound) / 32000:.1f} s of sound in {time.time() - start:.2f} s: {answer['text']}")
    return answer["text"]


check("English", "release plan" in text("en1"))
check("hot words", "ClickMic" in text("en2", words=["ClickMic", "Claude Code"]))
check("Chinese", "发布计划" in text("zh1", "zh-Hans"))
check("Traditional Chinese", "開個會" in text("tw1", "zh-Hant"))
check("mixed", "pull request" in text("mix1", "zh-Hans"))
check("Japanese", "会議" in text("ja1", "ja"))
check("Japanese next to Traditional Chinese", "会議" in text("ja1", "zh-Hant"))
check("silence", text("silence", "zh-Hans") == "")
check("silence with hot words", text("silence", "en", ["ClickMic", "Claude Code"]) == "")
check("noise", text("noise", "en", ["ClickMic", "Claude Code"]) == "")
check("nothing", text("empty", sound=b"") == "")
text("a tenth of a second", sound=wav("en1")[:3200])
check("an odd byte", isinstance(text("odd", sound=wav("silence")[:32001]), str))
check("unload", helper.ask("unload", model="qwen")["ok"])
check("after unload", helper.ask("transcribe", model="qwen", language="en")["error"] == "unknown_model")
check("quiet on standard error", b"ClickMic" not in helper.close().replace(b"clickmic-qwen3-asr", b""))

broken = Helper()
broken.process.stdin.write(struct.pack("<II", 1 << 30, 0))
broken.process.stdin.flush()
check("a frame that is too long", broken.process.wait(10) == 2)
sys.exit(1 if failures else 0)
