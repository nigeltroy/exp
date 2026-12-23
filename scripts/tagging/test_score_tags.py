import io
import json
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path

import score_tags as s

FILTER = s.Filter.from_swift(s.EXTRACTION.read_text(encoding="utf-8"))


def photo(id="0001", words=(), labels=(), verdict=None, experiences=(), found=(), stage="skipped", kind="photo",
          passed=False, day="2026-03-14", notes=""):
    """One photo as TagExportFile encodes it."""
    return {
        "id": id, "image": f"images/{id}.jpg", "takenOn": day, "kind": kind, "location": None,
        "exp": {"stage": stage, "filter": None if passed is None else {"passed": passed, "reason": ""}, "words": list(words),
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
    def test_reads_the_numbers_from_swift(self):
        self.assertGreater(FILTER.minimum_words, 0)
        self.assertTrue(0 < FILTER.threshold < 1)
        self.assertGreater(FILTER.max_labels, 0)
        self.assertIn("storefront", FILTER.hints)

    def test_matches_the_cases_in_PhotoTaggingTests(self):
        self.assertTrue(FILTER.now(photo(words=["one two", "three"])))
        self.assertFalse(FILTER.now(photo(words=["one two"], labels=[("dog", 0.9)])))
        self.assertTrue(FILTER.now(photo(labels=[("dog", 0.9), ("storefront", 0.8)])))

    def test_uses_only_the_first_labels_above_the_threshold(self):
        weak = photo(labels=[("storefront", FILTER.threshold)])
        self.assertFalse(FILTER.now(weak))
        late = photo(labels=[("dog", 0.9)] * FILTER.max_labels + [("storefront", 0.8)])
        self.assertFalse(FILTER.now(late))

    def test_any_changed_part_of_the_filter_is_an_error(self):
        swift = s.EXTRACTION.read_text(encoding="utf-8")
        for name, old, new in (
            ("isCandidate", "|| !matchingLabels", "&& !matchingLabels"),
            ("wordCount", ".split(whereSeparator: \\.isWhitespace).count", ".count"),
            ("matchingLabels", "label.localizedCaseInsensitiveContains($0)", "label == $0"),
            ("usedLabels", "all.filter { $0.confidence > labelThreshold }", "all.filter { $0.confidence >= 0.2 }"),
            ("analyze", "            .filter { $0.confidence > labelThreshold }", "            .filter { $0.confidence >= 0.2 }"),
        ):
            with self.subTest(name):
                self.assertEqual(swift.count(old), 1)
                with self.assertRaisesRegex(s.ScoreError, f"^{name} changed"):
                    s.Filter.from_swift(swift.replace(old, new))

    def test_new_numbers_and_hints_are_picked_up(self):
        swift = s.EXTRACTION.read_text(encoding="utf-8")
        changed = s.Filter.from_swift(swift.replace("minimumWords = 3", "minimumWords = 7").replace('"menu"', '"menu", "neon"'))
        self.assertEqual(changed.minimum_words, 7)
        self.assertIn("neon", changed.hints)

    def test_never_without_words(self):
        rule = FILTER.rules()["Filter now, never without words"]
        self.assertFalse(rule(photo(labels=[("food", 0.9)])))
        self.assertTrue(rule(photo(words=["Marrow"], labels=[("storefront", 0.9)])))
        self.assertFalse(rule(photo(words=["Marrow"])))


class ScoreTests(unittest.TestCase):
    def test_what_should_be_read(self):
        self.assertIs(s.should_read(photo(verdict="keep")), True)
        self.assertIs(s.should_read(photo(verdict="filterOut", experiences=[said("missed")])), False)
        self.assertIs(s.should_read(photo(experiences=[said("missed")])), True)
        self.assertIsNone(s.should_read(photo(experiences=[said("notAnExperience", category=None, was="shop")])))
        self.assertIsNone(s.should_read(photo()))

    def test_filter_mistakes(self):
        photos = [photo("1", words=["Marrow"], verdict="keep"), photo("2", words=["a b c"], verdict="keep"),
                  photo("3", words=["TOTAL 23.40 CARD"], verdict="filterOut"), photo("4", verdict="filterOut"), photo("5")]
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
        self.assertIn("0 to read, 0 to filter out, 0 with no answer, 2 shared or never checked", text)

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
