#!/usr/bin/env python3
"""Tests a built speech helper through its protocol, with real models.

    helpers/tinyasr/test.py <program> <folder with the models> [--measure]

The folder holds the unpacked models (zh.tzf, fr-de.tzf, silero_vad.onnx, ...). A language without its model is
skipped. The speech comes from the voices of macOS and is written to files, so nothing is played aloud.
"""

import argparse
import array
import difflib
import json
import os
import queue
import re
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import wave

RATE = 16_000
PACKS = {
    "en": "en-es-it-pt", "es": "en-es-it-pt", "pt": "en-es-it-pt", "fr": "fr-de", "de": "fr-de",
    "ja": "ja", "ko": "ko", "zh-Hans": "zh", "zh-Hant": "zh",
}
# Language: the voices of macOS, and two sentences.
SPEECH = {
    "en": ("en_US", "Let's meet this afternoon and talk about the new plan.", "Please bring your notes."),
    "es": ("es_ES", "Esta tarde hablaremos del nuevo plan.", "Por favor, trae tus notas."),
    "pt": ("pt_BR", "Hoje à tarde vamos falar sobre o novo plano.", "Por favor, traga suas anotações."),
    "fr": ("fr_FR", "Cet après-midi, nous parlerons du nouveau plan.", "Apportez vos notes, s'il vous plaît."),
    "de": ("de_DE", "Heute Nachmittag besprechen wir den neuen Plan.", "Bitte bringt eure Notizen mit."),
    "ja": ("ja_JP", "今日の午後に会議をします。", "資料を準備してください。"),
    "ko": ("ko_KR", "오늘 오후에 회의를 합니다.", "자료를 준비해 주세요."),
    "zh-Hans": ("zh_CN", "今天下午我们讨论一下新的计划。", "请大家提前准备好材料。"),
    "zh-Hant": ("zh_TW", "今天下午我們討論一下新的計畫。", "請大家提前準備好材料。"),
}
OPTIONS = argparse.Namespace()


class Helper:
    """One running helper."""

    def __init__(self):
        self.process = subprocess.Popen(
            [OPTIONS.program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.lines = queue.Queue()
        self.last_id = 0
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            self.lines.put(line)
        self.lines.put(None)

    def close(self):
        if self.process.poll() is None:
            self.process.kill()
        self.process.wait()
        for pipe in (self.process.stdin, self.process.stdout, self.process.stderr):
            try:
                pipe.close()
            except BrokenPipeError:
                pass

    def write(self, data):
        self.process.stdin.write(data)
        self.process.stdin.flush()

    def send(self, message, sound=b""):
        data = message if isinstance(message, bytes) else json.dumps(message).encode()
        self.write(struct.pack("<II", len(data), len(sound)) + data + sound)

    def receive(self, timeout=30):
        """The next line, or None if the helper has closed its output."""
        line = self.lines.get(timeout=timeout)
        return None if line is None else json.loads(line)

    def request(self, op, sound=b"", **fields):
        self.last_id += 1
        self.send({"op": op, "id": self.last_id, **fields}, sound)
        return self.last_id

    def ask(self, op, sound=b"", **fields):
        """The answer to a request, and the events that came before it."""
        number, events = self.request(op, sound, **fields), []
        while True:
            line = self.receive()
            if line is None:
                raise AssertionError(f"the helper ended: {self.process.stderr.read().decode()}")
            if "event" not in line:
                assert line["id"] == number, line
                return line, events
            events.append(line)

    def load(self, name, threads=4):
        files = {"lid" if name == "tinylid" else "asr": model(f"{name}.bin" if name == "tinylid" else f"{name}.tzf")}
        files["vad"] = model("silero_vad.onnx")
        answer, _ = self.ask("load", model=name, files=files, threads=threads)
        assert answer["ok"], answer
        return answer


def model(name):
    return os.path.join(OPTIONS.models, name)


def has_model(name):
    return os.path.exists(model(name))


def silence(seconds):
    return bytes(int(seconds * RATE) * 2)


def seconds(sound):
    return len(sound) / 2 / RATE


def pieces(sound, length=0.1):
    size = int(length * RATE) * 2
    return [sound[i:i + size] for i in range(0, len(sound), size)]


_voices = {}
_spoken = {}


def speak(locale, text):
    """The text as sound, from a voice of macOS."""
    if not _voices:
        listing = subprocess.run(["say", "-v", "?"], capture_output=True, text=True, check=True).stdout
        for line in listing.splitlines():
            found = re.match(r"(.+?)\s+([a-z]{2}_[A-Z]{2})\s+#", line)
            # The voices with a language in their names are small ones for old Macs, the ones without sound better.
            if found:
                _voices.setdefault(found[2], []).append(found[1])
    if locale not in _voices:
        raise unittest.SkipTest(f"this Mac has no voice for {locale}")
    if (locale, text) not in _spoken:
        preferred = {"en_US": "Samantha", "de_DE": "Anna", "fr_FR": "Thomas", "es_ES": "Mónica", "pt_BR": "Luciana",
                     "ja_JP": "Kyoko", "ko_KR": "Yuna", "zh_CN": "Tingting", "zh_TW": "Meijia"}.get(locale, "")
        voices = _voices[locale]
        voice = next((v for v in voices if v.startswith(preferred)), voices[0])
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "speech.wav")
            subprocess.run(["say", "-v", voice, "-o", path, f"--data-format=LEI16@{RATE}", "--file-format=WAVE", text],
                           check=True)
            with wave.open(path) as file:
                _spoken[locale, text] = file.readframes(file.getnframes())
    return _spoken[locale, text]


def letters(text):
    return "".join(c for c in text.lower() if c.isalnum())


def likeness(a, b):
    return difflib.SequenceMatcher(None, letters(a), letters(b), autojunk=False).ratio()


class HelperTest(unittest.TestCase):
    def setUp(self):
        self.helper = Helper()
        self.addCleanup(self.helper.close)

    def assertFails(self, code, op, sound=b"", **fields):
        answer, events = self.helper.ask(op, sound, **fields)
        self.assertEqual((answer["ok"], answer.get("error"), events), (False, code, []), answer)
        self.assertIsInstance(answer["message"], str)

    def assertLike(self, text, expected):
        self.assertGreater(likeness(text, expected), 0.85, f"{text!r} is not like {expected!r}")

    def assertEnds(self, status, timeout=10):
        self.assertEqual(self.helper.process.wait(timeout), status)
        return self.helper.process.stderr.read().decode()


class Basics(HelperTest):
    def test_hello(self):
        answer, _ = self.helper.ask("hello")
        self.assertEqual((answer["ok"], answer["protocol"], answer["engine"]), (True, 1, "tinyasr"))
        self.assertTrue(answer["version"])

    def test_ends_with_its_input(self):
        self.helper.ask("hello")
        self.helper.process.stdin.close()
        self.assertEqual(self.assertEnds(0), "")

    def test_bad_requests(self):
        self.assertFails("unknown_op", "dance")
        self.assertFails("bad_request", "load")
        self.assertFails("bad_request", "load", model="x", files={"asr": "/x"})
        self.assertFails("bad_request", "load", model="x", files={"vad": "/x"})
        self.assertFails("bad_request", "load", model="x", files={"asr": "/x", "lid": "/x", "vad": "/x"})
        self.assertFails("load_failed", "load", model="x", files={"asr": "/missing", "vad": "/missing"})
        self.assertFails("load_failed", "load", model="x", files={"asr": OPTIONS.program, "vad": OPTIONS.program})
        self.assertFails("load_failed", "load", model="x", files={"lid": OPTIONS.program, "vad": OPTIONS.program})
        self.assertFails("unknown_model", "unload", model="x")
        self.assertFails("unknown_model", "transcribe", model="x", language="en")
        self.assertFails("unknown_model", "detect", model="x", candidates=["en"])
        self.assertFails("unknown_model", "live.start", session=1, model="x", language="en")
        self.assertFails("bad_request", "live.start", model="x", language="en")
        self.assertFails("bad_request", "live.finish")
        self.assertFails("unknown_session", "live.finish", session=1)
        # Nobody can wait for these.
        self.helper.send({"op": "live.audio", "session": 9}, silence(1))
        self.helper.send({"op": "live.audio"}, silence(1))
        self.helper.send({"op": "live.cancel", "session": 9})
        self.assertTrue(self.helper.ask("hello", unknown=[1, {"a": None}])[0]["ok"])

    def test_requests_that_cannot_be_read(self):
        for data in (b"{", b"\xff\xfe", b"[]", b"", b'{"op":"hello"}', b'{"op":"hello","id":"1"}', b"[" * 100_000):
            self.helper.send(data)
            answer = self.helper.receive()
            self.assertEqual((answer["id"], answer["ok"], answer["error"]), (None, False, "bad_request"))
        self.assertTrue(self.helper.ask("hello")[0]["ok"])

    def test_frames_that_are_too_long(self):
        for lengths in ((2**20 + 1, 0), (2, 64 * 2**20 + 1)):
            helper = Helper()
            self.addCleanup(helper.close)
            helper.write(struct.pack("<II", *lengths))
            self.assertEqual(helper.process.wait(10), 2)
            self.assertIn("too long", helper.process.stderr.read().decode())

    def test_an_input_that_ends_inside_a_frame(self):
        self.helper.write(struct.pack("<II", 10, 0) + b"{")
        self.helper.process.stdin.close()
        self.assertIn("ended inside a frame", self.assertEnds(2))


class Recognition(HelperTest):
    def load(self, language):
        name = PACKS[language]
        if not has_model(f"{name}.tzf"):
            self.skipTest(f"{name}.tzf is missing")
        answer = self.helper.load(name)
        self.assertIn(language, answer["languages"])
        return name

    def transcribe(self, language, sound, hot_words=()):
        answer, _ = self.helper.ask(
            "transcribe", sound, model=PACKS[language], language=language, hotWords=list(hot_words))
        self.assertTrue(answer["ok"], answer)
        return answer

    def live(self, session, language, sound, hot_words=()):
        """The events of a whole session, sent as fast as possible."""
        answer, _ = self.helper.ask(
            "live.start", session=session, model=PACKS[language], language=language, hotWords=list(hot_words))
        self.assertTrue(answer["ok"], answer)
        for piece in pieces(sound):
            self.helper.send({"op": "live.audio", "session": session}, piece)
        answer, events = self.helper.ask("live.finish", session=session)
        self.assertTrue(answer["ok"], answer)
        return events

    def assertLive(self, events, session):
        """Settled text only grows, every event is different, and nothing is open at the end."""
        settled, last = "", None
        for event in events:
            self.assertEqual((event["event"], event["session"]), ("live", session))
            self.assertTrue(event["settled"].startswith(settled))
            settled = event["settled"]
            self.assertNotEqual((event["settled"], event["open"]), last)
            last = (event["settled"], event["open"])
        self.assertEqual(events[-1]["open"], "")

    def test_every_language(self):
        for language, (locale, first, second) in SPEECH.items():
            with self.subTest(language):
                name = self.load(language)
                separator = "" if language[:2] in ("zh", "ja") else " "
                expected = first + separator + second
                answer = self.transcribe(language, speak(locale, first) + silence(0.4))
                self.assertLike(answer["text"], first)
                # Only this language pack hears whether a sentence is over.
                self.assertIs(answer["endsSentence"], True if name == "en-es-it-pt" else None)
                events = self.live(1, language, speak(locale, first) + silence(0.9) + speak(locale, second) + silence(0.4))
                self.assertLive(events, 1)
                self.assertLike(events[-1]["settled"], expected)
                for text in (answer["text"], *(e["settled"] + e["open"] for e in events)):
                    self.assertEqual(text, text.strip())
                    self.assertNotIn("  ", text)
                    if separator == "":
                        self.assertNotIn(" ", text)
                self.assertTrue(self.helper.ask("unload", model=name)[0]["ok"])

    def test_loading_again_answers_at_once(self):
        name = self.load("en")
        start = time.monotonic()
        self.load("en")
        self.assertLess(time.monotonic() - start, 0.05)
        self.assertTrue(self.helper.ask("unload", model=name)[0]["ok"])
        self.assertFails("unknown_model", "transcribe", model=name, language="en")

    def test_silence_has_no_text(self):
        self.load("en")
        for sound in (b"", silence(0.01), silence(0.3), silence(3)):
            answer = self.transcribe("en", sound)
            self.assertEqual((answer["text"], answer["endsSentence"]), ("", None))
            self.assertEqual(self.live(1, "en", sound), [])

    def test_a_sentence_that_goes_on(self):
        self.load("en")
        sound = speak("en_US", "I think that we should probably go to the")
        answer = self.transcribe("en", sound)
        self.assertIs(answer["endsSentence"], False, answer)
        self.assertRegex(answer["text"], r"(\.\.\.|…)$")

    def test_wrong_arguments(self):
        name = self.load("en")
        sound = silence(0.5)
        self.assertFails("unknown_language", "transcribe", sound, model=name, language="ja")
        self.assertFails("unknown_language", "transcribe", sound, model=name, language="")
        self.assertFails("bad_request", "transcribe", sound, model=name)
        self.assertFails("bad_request", "transcribe", sound + b"x", model=name, language="en")
        self.assertFails("bad_request", "transcribe", sound, model=name, language="en", hotWords=[1])
        self.assertFails("bad_request", "transcribe", sound, model=name, language="en", hotWords="x")
        self.assertFails("bad_request", "detect", sound, model=name, candidates=["en"])
        self.assertFails("unknown_language", "live.start", session=1, model=name, language="ja")
        self.assertTrue(self.helper.ask("live.start", session=1, model=name, language="en")[0]["ok"])
        self.assertFails("bad_request", "live.start", session=1, model=name, language="en")
        self.helper.send({"op": "live.audio", "session": 1}, b"x")
        self.assertEqual(self.helper.receive()["event"], "live.error")
        self.assertFails("unknown_session", "live.finish", session=1)

    def test_live_text_comes_while_speaking(self):
        name = self.load("en")
        locale, first, second = SPEECH["en"]
        sound = speak(locale, first) + silence(1.5) + speak(locale, second)
        self.helper.ask("live.start", session=5, model=name, language="en", hotWords=[])
        for piece in pieces(sound):
            self.helper.send({"op": "live.audio", "session": 5}, piece)
        texts = []
        while not (texts and texts[-1]["settled"]):
            texts.append(self.helper.receive())
        self.assertTrue(any(e["open"] and not e["settled"] for e in texts))
        self.assertTrue(self.helper.ask("live.finish", session=5)[0]["ok"])

    def test_two_sessions_at_once(self):
        name = self.load("en")
        sounds = {n: speak("en_US", text) for n, text in enumerate(SPEECH["en"][1:])}
        for n in sounds:
            self.helper.ask("live.start", session=n, model=name, language="en")
        for n, sound in sounds.items():
            for piece in pieces(sound):
                self.helper.send({"op": "live.audio", "session": n}, piece)
        # The model stays until the sessions are over.
        self.helper.request("unload", model=name)
        last = {}
        for n in sounds:
            self.helper.request("live.finish", session=n)
        answers = 0
        while answers < 3:
            line = self.helper.receive()
            if "event" in line:
                last[line["session"]] = line["settled"]
            else:
                self.assertTrue(line["ok"], line)
                answers += 1
        for n, text in last.items():
            self.assertLike(text, SPEECH["en"][1 + n])

    def test_cancel(self):
        name = self.load("en")
        long = (speak(*SPEECH["en"][:2]) + silence(0.5)) * 10
        for number, wait in ((1, True), (2, False)):
            self.helper.ask("live.start", session=number, model=name, language="en")
            self.helper.send({"op": "live.audio", "session": number}, long)
            for piece in pieces(long):
                self.helper.send({"op": "live.audio", "session": number}, piece)
            if wait:
                self.helper.receive()  # The recognizer is in the middle of it.
            self.helper.request("live.finish", session=number)
            start = time.monotonic()
            self.helper.send({"op": "live.cancel", "session": number})
            finish, hello, lines = self.helper.last_id, self.helper.request("hello"), []
            while not lines or lines[-1].get("id") != hello:
                lines.append(self.helper.receive())
            self.assertLess(time.monotonic() - start, 1)
            answer = next(line for line in lines if line.get("id") == finish)
            self.assertEqual((answer["ok"], answer.get("error")), (False, "unknown_session"))
        # The number can be used again.
        events = self.live(1, "en", speak(*SPEECH["en"][:2]))
        self.assertLike(events[-1]["settled"], SPEECH["en"][1])

    def test_closing_the_input_ends_a_running_recognition(self):
        name = self.load("en")
        self.helper.request("transcribe", speak(*SPEECH["en"][:2]) * 40, model=name, language="en")
        self.helper.process.stdin.close()
        self.assertEqual(self.assertEnds(0, timeout=2), "")

    def test_hot_words(self):
        self.load("en")
        sound = speak("en_US", "We flew to Reykjavik in May.")
        plain = self.transcribe("en", sound)["text"]
        self.assertNotIn("Reykjavik", plain)
        self.assertIn("Reykjavik", self.transcribe("en", sound, ["Reykjavik"])["text"])
        self.assertIn("Reykjavik", self.live(1, "en", sound, ["Reykjavik"])[-1]["settled"])
        nothing = ["", " ", "a", "I", "s", ".", "\u0000", "巧", "😀", "\n", "\ud83d", "x" * 5000]
        self.assertEqual(self.transcribe("en", sound, nothing)["text"], plain)
        many = [f"Notinthere{n}" for n in range(900)]
        self.assertEqual(self.transcribe("en", sound, many)["text"], plain)
        self.assertIn("Reykjavik", self.transcribe("en", sound, [*many, "Reykjavik"])["text"])

    def test_hot_words_inside_chinese_text(self):
        self.load("zh-Hans")
        sound = speak("zh_CN", "我在用巧麦说话。")
        self.assertNotIn("巧麦", self.transcribe("zh-Hans", sound)["text"])
        self.assertIn("巧麦", self.transcribe("zh-Hans", sound, ["巧麦"])["text"])

    def test_detect(self):
        if not has_model("tinylid.bin"):
            self.skipTest("tinylid.bin is missing")
        self.helper.load("tinylid")
        candidates = ["en", "de", "es", "fr", "pt", "ja", "ko", "zh-Hans", "zh-Hant"]
        for language, (locale, first, _) in SPEECH.items():
            with self.subTest(language):
                answer, _ = self.helper.ask("detect", speak(locale, first), model="tinylid", candidates=candidates)
                self.assertEqual(answer["language"], language[:2], answer)
                self.assertTrue(0.5 < answer["probability"] <= 1, answer)
        for sound in (b"", silence(2)):
            answer, _ = self.helper.ask("detect", sound, model="tinylid", candidates=candidates)
            self.assertEqual((answer["ok"], answer["language"]), (True, None))
        self.assertFails("unknown_language", "detect", model="tinylid", candidates=["xx"])
        self.assertFails("unknown_language", "detect", model="tinylid", candidates=[])
        self.assertFails("bad_request", "transcribe", model="tinylid", language="en")


def memory(process):
    """Megabytes, as Activity Monitor counts them."""
    listing = subprocess.run(["footprint", str(process.pid)], capture_output=True, text=True).stdout
    found = re.search(r"Footprint: ([\d.]+) (KB|MB|GB)", listing)
    return float(found[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[found[2]] if found else float("nan")


def measure():
    """Prints how long things take, for a recording of ten seconds in every language."""
    helper = Helper()
    print(f"memory without a model: {memory(helper.process):.0f} MB")
    loaded = set()
    for language, (locale, first, second) in SPEECH.items():
        name = PACKS[language]
        if not has_model(f"{name}.tzf"):
            continue
        if name not in loaded:
            start = time.monotonic()
            helper.load(name)
            loaded.add(name)
            print(f"load {name}: {(time.monotonic() - start) * 1000:.0f} ms, "
                  f"memory with {len(loaded)}: {memory(helper.process):.0f} MB")
        sound = speak(locale, first) + silence(0.5) + speak(locale, second)
        sound = (sound + silence(0.5) + sound)[:10 * RATE * 2]
        times = []
        for _ in range(3):
            start = time.monotonic()
            helper.ask("transcribe", sound, model=name, language=language)
            times.append((time.monotonic() - start) * 1000)
        # In real time, as someone would speak.
        helper.ask("live.start", session=1, model=name, language=language)
        begin, first_text = time.monotonic(), None
        for i, piece in enumerate(pieces(sound)):
            time.sleep(max(0, begin + (i + 1) * 0.1 - time.monotonic()))
            helper.send({"op": "live.audio", "session": 1}, piece)
            if first_text is None and not helper.lines.empty():
                first_text = time.monotonic() - begin
        start = time.monotonic()
        helper.ask("live.finish", session=1)
        finish = (time.monotonic() - start) * 1000
        print(f"{language}, {seconds(sound):.1f} s: transcribe {min(times):.0f} to {max(times):.0f} ms, "
              f"live.finish {finish:.0f} ms, first live text after {first_text or 0:.1f} s")
    print(f"memory after all of that: {memory(helper.process):.0f} MB")
    helper.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("program", help="the built clickmic-tinyasr")
    parser.add_argument("models", help="the folder with the unpacked models")
    parser.add_argument("--measure", action="store_true", help="print times and memory instead of testing")
    parser.add_argument("tests", nargs="*", help="only these tests, for example Recognition.test_cancel")
    parser.parse_args(namespace=OPTIONS)
    if not has_model("silero_vad.onnx"):
        parser.error(f"silero_vad.onnx is missing in {OPTIONS.models}")
    if OPTIONS.measure:
        return measure()
    unittest.main(argv=[sys.argv[0], *OPTIONS.tests])


if __name__ == "__main__":
    main()
