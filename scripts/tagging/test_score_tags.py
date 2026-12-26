import io
import json
import re
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path

import score_tags as s

SWIFT = s.PHOTO_FILTER.read_text(encoding="utf-8")
FILTER = s.Filter(SWIFT)


def photo(id="0001", words=(), labels=(), verdict=None, experiences=(), found=(), stage="skipped", kind="photo",
          passed=False, day="2026-03-14", notes="", face=False):
    """One photo as TagExportFile encodes it."""
    return {
        "id": id, "image": f"images/{id}.jpg", "takenOn": day, "kind": kind, "location": None,
        "exp": {"stage": stage, "filter": None if passed is None else {
            "passed": passed, "reason": "", "version": 1 if face is None else 3, "face": face}, "words": list(words),
                "labels": [{"name": n, "confidence": c} for n, c in labels], "provider": None, "modelOutput": None,
                "found": [{"name": n, "summary": "", "category": "shop", "address": "", "openingHours": "", "eventDate": ""}
                          for n in found]},
        "you": {"verdict": verdict, "tagsAdded": [], "tagsRemoved": [], "experiences": list(experiences), "notes": notes},
        "reports": [],
    }


def said(status, name="Marrow Kitchen", category="restaurant", **more):
    return {"name": name, "category": category, "status": status, **more}


def export(*photos, at="2026-12-22T17:05:00Z"):
    return {"format": 1, "app": {"version": "1.0", "build": "42", "exportedAt": at}, "prompt": "", "categories": [],
            "photos": list(photos)}


class FilterTests(unittest.TestCase):
    """The same cases as PhotoFilterTests.swift."""

    def test_screenshots(self):
        self.assertTrue(FILTER.now(photo(words=["one two", "three"], kind="screenshot", face=True)))
        self.assertFalse(FILTER.now(photo(words=["one two"], labels=[("poster", 0.9)], kind="screenshot")))

    def test_exp_itself(self):
        for words in (["Hollow Oak", "Map", "To-do", "Settings"], ["Hollow Oak", "Map To-do Settings"],
                      ["exp.", "Corduroy Lounge", "Map", "op-ol", "Settings"], ["What it is", "Restaurant", "Found"],
                      ["Hollow Oak", "Deleteexperience"], ["QUEEN ST E", "exp.", "Corduroy Lounge"], ["Hollow Oak", "ALSO IN THIS PHOTO"]):
            with self.subTest(words):
                self.assertFalse(FILTER.now(photo(words=words, labels=[("storefront", 0.9)], kind="screenshot")))
        for words in (["Hollow Oak", "Map", "Settings"], ["Night Market", "What it is", "Where"], ["Milk 2L", "EXP. 12/27"]):
            with self.subTest(words):
                self.assertTrue(FILTER.now(photo(words=words, kind="screenshot")))

    def test_a_photographed_label_can_say_exp(self):
        self.assertTrue(FILTER.now(photo(words=["Milk 2 litres", "exp.", "12/27 best before"])))

    def test_the_app_still_uses_the_wording_exp_is_recognised_by(self):
        app = s.PHOTO_FILTER.parents[2]
        views = "".join(p.read_text(encoding="utf-8") for folder in ("App", "Features", "Models") for p in (app / folder).rglob("*.swift"))
        self.assertEqual(FILTER.exp_tabs, re.findall(r'Tab\("([^"]+)"', views)[:3])
        # On a screen the app no longer has, but older screenshots of it are still in people's libraries.
        retired = ["Your experiences will pop up on the map", "Go to my map"]
        self.assertLessEqual(set(retired), set(FILTER.exp_phrases))
        for phrase in [p for p in FILTER.exp_phrases if p not in retired] + ["What it is", "Found"]:
            with self.subTest(phrase):
                self.assertTrue(phrase in views)

    def test_photos(self):
        self.assertTrue(FILTER.now(photo(words=["one two three four five"])))
        self.assertFalse(FILTER.now(photo(words=["one two three four"])))
        self.assertFalse(FILTER.now(photo(words=["one two three four five"], labels=[("storefront", 0.9)], face=True)))

    def test_labels(self):
        for label, confidence, passes in (("magazine", 0.3, True), ("magazine", 0.29, False), ("bookshelf", 0.9, False),
                                          ("storefront", 0.15, True), ("storefront", 0.14, False), ("supermarket", 0.2, True),
                                          ("furniture", 0.9, False)):
            with self.subTest(label=label, confidence=confidence):
                self.assertIs(FILTER.now(photo(labels=[("street", 0.95), (label, confidence)])), passes)

    def test_any_changed_part_of_the_filter_is_an_error(self):
        for name, old, new in (("pass", "guard !hasFace else { return nil }", ""),
                               ("matchingLabels", "printedLabels.contains(label.name)", "true"),
                               ("wordCount", ".split(whereSeparator: \\.isWhitespace).count", ".count")):
            with self.subTest(name):
                self.assertEqual(SWIFT.count(old), 1)
                with self.assertRaisesRegex(s.ScoreError, f"^{name} changed"):
                    s.Filter(SWIFT.replace(old, new))

    def test_new_numbers_and_labels_are_picked_up(self):
        changed = s.Filter(re.sub(r"photoWords = \d+", "photoWords = 77", SWIFT).replace('"storefront"', '"storefront", "neon"'))
        self.assertEqual(changed.photo_words, 77)
        self.assertIn("neon", changed.place_hints)

    def test_other_rules(self):
        rules = FILTER.rules()
        wordless = photo(labels=[("storefront", 0.9)])
        self.assertTrue(FILTER.now(wordless))
        self.assertFalse(rules["Filter now, never without words"](wordless))
        face = photo(labels=[("poster", 0.9)], face=True)
        self.assertFalse(FILTER.now(face))
        self.assertTrue(rules["Filter now, faces allowed"](face))
        self.assertTrue(rules["Filter before (version 1)"](photo(labels=[("furniture", 0.9)])))


class ScoreTests(unittest.TestCase):
    def test_what_should_be_read(self):
        self.assertIs(s.should_read(photo(verdict="keep")), True)
        self.assertIs(s.should_read(photo(verdict="filterOut", experiences=[said("missed")])), False)
        self.assertIs(s.should_read(photo(experiences=[said("missed")])), True)
        self.assertIsNone(s.should_read(photo(experiences=[said("notAnExperience", category=None, was="shop")])))
        self.assertIsNone(s.should_read(photo()))

    def test_filter_mistakes(self):
        photos = [photo("1", words=["Marrow"], verdict="keep"), photo("2", words=["a b c d e"], verdict="keep"),
                  photo("3", words=["TOTAL 23.40 CARD THANK YOU"], verdict="filterOut"), photo("4", verdict="filterOut"), photo("5")]
        skipped, passed = s.score_rule(FILTER.now, photos)
        self.assertEqual([p["id"] for p in skipped], ["1"])
        self.assertEqual([p["id"] for p in passed], ["3"])

    def test_finds(self):
        result = s.score_finds([
            photo("1", found=["A", "B"], stage="found", experiences=[said("notAnExperience", "A", None, was="shop"),
                                                                     said("recategorised", "B", was="shop"), said("missed", "C")]),
            photo("2", found=["D"], stage="found", verdict="filterOut", experiences=[said("missed", "hidden")]),
            photo("3", stage="skipped", experiences=[said("missed", "E", None)]),
            photo("4", stage=None, passed=None, experiences=[said("missed", "F")]),
            photo("5", found=["not looked at"], stage="found"),
        ])
        self.assertEqual(result["finds"], 3)
        self.assertEqual([n for _, n in result["wrong"]], ["A", "D"])
        self.assertEqual([n for _, n in result["category"]], ["B: shop, should be restaurant"])
        self.assertEqual([[n for _, n in result[k]] for k in ("missed_filter", "missed_ai", "missed_other")], [["E"], ["C"], ["F"]])

    def test_shared_and_unchecked_photos_stay_out_of_the_filter_score(self):
        text = s.report([photo(kind="shared", verdict="keep", passed=True), photo(passed=None, stage=None, verdict="keep")], FILTER)
        self.assertIn("0 to read, 0 to filter out, 0 with no answer, 2 shared or not checked", text)

    def test_photos_never_checked_for_faces_are_not_scored(self):
        old = [photo("1", face=None, verdict="keep", passed=True), photo("2", face=None, verdict="keep", kind="screenshot", passed=True)]
        text = s.report(old, FILTER)
        self.assertIn("1 to read, 0 to filter out, 0 with no answer, 1 shared or not checked", text)
        self.assertNotIn("answers differently", text)

    def test_says_when_the_app_answered_differently(self):
        self.assertIn("answers differently", s.report([photo("0007", passed=True)], FILTER))
        self.assertNotIn("answers differently", s.report([photo("0007", passed=False)], FILTER))


class ReportedTests(unittest.TestCase):
    def test_reported_photos_are_counted_and_listed_but_not_scored(self):
        reported = {**photo("0009", stage="found", found=["A"], passed=True, words=["a b c"]),
                    "reports": [{"reason": "wrongCategory", "details": "It's a\ncafe", "createdAt": "2026-12-22T17:05:00Z"}]}
        text = s.report([reported], FILTER, list_photos=True)
        self.assertIn("Reported from the app, not scored: 1 photos", text)
        self.assertIn("0009 wrongCategory: It's a cafe", text)
        self.assertIn("Not an experience: 0 of 0", text)


class ExportTests(unittest.TestCase):
    def test_newest_answer_wins_and_photos_count_once(self):
        labels = [("wood", 0.62)]
        old = export(photo("0001", labels=labels, verdict="keep"), photo("0002", labels=[("dog", 0.9)]))
        new = export(photo("0001", labels=labels, verdict="filterOut"), at="2026-12-23T09:00:00Z")
        photos = s.merge([("new.zip", new), ("old.zip", old)])
        self.assertEqual({p["id"]: p["you"]["verdict"] for p in photos}, {"new.zip/0001": "filterOut", "old.zip/0002": None})

    def test_photos_without_labels_are_never_merged(self):
        self.assertEqual(len(s.merge([("a", export(photo("0001"), photo("0002")))])), 2)

    def test_exports_with_the_same_name_stay_apart(self):
        first, second = export(photo("0001", verdict="keep")), export(photo("0001", verdict="filterOut"), at="2026-12-22T19:00:00Z")
        photos = s.merge([("photos.json", first), ("photos.json", second)])
        self.assertEqual({p["id"]: p["you"]["verdict"] for p in photos},
                         {"1:photos.json/0001": "keep", "2:photos.json/0001": "filterOut"})

    def test_split_keeps_a_day_together_and_uses_both_sides(self):
        self.assertEqual(s.is_held_back(photo("1")), s.is_held_back(photo("2", words=["other"])))
        days = [s.is_held_back(photo(day=f"2026-{m:02}-{d:02}")) for m in range(1, 13) for d in range(1, 29)]
        self.assertTrue(0.2 < sum(days) / len(days) < 0.4)

    def test_reads_the_zip_and_prints_both_parts(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "exp-tags-2026-12-22.zip"
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("exp-tags-2026-12-22/README.md", "")
                archive.writestr("exp-tags-2026-12-22/photos.json",
                                 json.dumps(export(photo(words=["Marrow"], verdict="keep", notes="Real sign"))))
            out = io.StringIO()
            with redirect_stdout(out):
                s.main([str(path), "--list"])
                s.main([str(path), "--part", "tune"])
                s.main([str(path), "--part", "check"])
            self.assertIn('0001 photo, 1 words, matching labels: none  Note: "Real sign"', out.getvalue())
            self.assertEqual(out.getvalue().count("\n1 photos."), 1)  # In one of the two parts.

    def test_other_files_are_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "photos.json"
            for content in ("{}", "[]", "not json"):
                path.write_text(content)
                with self.assertRaises(s.ScoreError):
                    s.read_export(path)


if __name__ == "__main__":
    unittest.main()
