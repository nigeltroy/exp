#!/usr/bin/env python3
"""Scores exp.'s photo filter and AI finds against a photo tagging export.

  score_tags.py exp-tags-2026-12-22.zip [more exports...]
  score_tags.py EXPORT --part tune     only the photos to tune on (about 70%)
  score_tags.py EXPORT --part check    only the photos held back to check a change
  score_tags.py EXPORT --list          also name each photo that went wrong

Exports come from Settings > Developer > Photo tagging. They hold someone's own photos: never commit them, and
keep --list output (notes, place names) out of commits and pull requests too.
Only the words, labels and answers in photos.json are read. Nothing is extracted or sent anywhere.

The filter is replayed from the words, labels and faces, with its numbers and label names read from
PhotoFilter.swift, so "Filter now" is always the filter in this checkout. Other rules are shown beside it.
Photos read before the filter looked for faces can't be replayed, so they aren't scored, apart from screenshots.
Trying a new prompt needs the AI itself; this only scores the finds already in the export.

What counts as a photo exp. should read: marked Keep, or not marked but with a place added or a category
corrected. Marked Filter out: it shouldn't. Anything else isn't scored. Shared pictures skip the filter, so they
only count towards the finds. Problems reported from the app are counted and listed, but not scored.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import zipfile
from pathlib import Path

PHOTO_FILTER = Path(__file__).resolve().parents[2] / "Exp/Services/Extraction/PhotoFilter.swift"
# The Swift that `Filter` copies, by function. If Swift's changes, both have to be changed with it.
COPIED = {
    "pass": "if showsExp(text, isScreenshot: isScreenshot) { return nil } let words = wordCount(text) if isScreenshot { return words >= screenshotWords ? .screenshot : nil } guard !hasFace else { return nil } "
            "let matches = matchingLabels(labels) if !matches.isEmpty { return .labels(matches) } "
            "return words >= photoWords ? .words : nil",
    "matchingLabels": "labels.filter { label in (label.confidence >= printedThreshold && printedLabels.contains(label.name)) "
                      "|| (label.confidence >= placeThreshold && placeHints.contains { label.name.contains($0) }) }.map(\\.name)",
    "showsExp": 'let lines = Set(text.map(letters)) let all = letters(text.joined()) '
                'if expPhrases.contains(where: { all.contains(letters($0)) }) { return true } '
                'if all.contains(letters(expTabs.joined())) { return true } '
                '// As written: "EXP." is an expiry date. '
                'let wordmark = text.contains { ["exp.", "exp"].contains($0.trimmingCharacters(in: .whitespaces)) } '
                'if wordmark && isScreenshot { return true } '
                '// With the wordmark on the Map, one tab can be misread. '
                'let tabs = expTabs.filter { lines.contains(letters($0)) }.count '
                'if tabs == expTabs.count || (tabs == expTabs.count - 1 && wordmark) { return true } '
                'return lines.contains("whatitis") && (lines.contains("found") || wordmark)',
    "letters": "text.lowercased().filter { $0.isLetter || $0.isNumber }",
    "wordCount": 'text.joined(separator: " ").split(whereSeparator: \\.isWhitespace).count',
}
FORMAT = 1
CHECK_PERCENT = 30


class ScoreError(Exception):
    pass


# MARK: The filter

def letters(text):
    return "".join(c for c in text.lower() if c.isalnum())


class Filter:
    """PhotoFilter, with its numbers and labels read from the Swift."""

    def __init__(self, swift):
        def find(pattern, what):
            match = re.search(pattern, swift, re.S)
            if not match:
                raise ScoreError(f"Can't find {what} in PhotoFilter.swift. Update score_tags.py to match it.")
            return match.group(1)

        changed = [name for name, copied in COPIED.items()
                   if " ".join(find(rf"static func {name}\([^\n]*\{{\n(.*?)\n    \}}", name).split()) != copied]
        if changed:
            raise ScoreError(f"{', '.join(changed)} changed in PhotoFilter.swift. Update Filter and COPIED to match.")

        def number(name):
            return float(find(rf"static let {name}(?:: Float)? = ([\d.]+)\n", name))

        def strings(name):
            return re.findall(r'"([^"]+)"', find(rf"static let {name} = \[(.*?)\]", name))

        self.screenshot_words, self.photo_words = number("screenshotWords"), number("photoWords")
        self.printed_threshold, self.place_threshold = number("printedThreshold"), number("placeThreshold")
        self.printed_labels, self.place_hints = strings("printedLabels"), strings("placeHints")
        self.exp_phrases, self.exp_tabs = strings("expPhrases"), strings("expTabs")

    def words(self, photo):
        return sum(len(line.split()) for line in photo["exp"]["words"])

    def shows_exp(self, photo):
        """A picture of exp. itself."""
        text = photo["exp"]["words"]
        lines, everything = {letters(line) for line in text}, letters("".join(text))
        if any(letters(phrase) in everything for phrase in self.exp_phrases) or letters("".join(self.exp_tabs)) in everything:
            return True
        wordmark = any(line.strip() in ("exp.", "exp") for line in text)
        if wordmark and photo["kind"] == "screenshot":
            return True
        tabs = sum(letters(tab) in lines for tab in self.exp_tabs)
        if tabs == len(self.exp_tabs) or (tabs == len(self.exp_tabs) - 1 and wordmark):
            return True
        return "whatitis" in lines and ("found" in lines or wordmark)

    def matches(self, photo):
        """The matching labels. Exported confidences are rounded to 3 decimals, so one just under a threshold can
        count here and not in the app; the report says when the answers differ."""
        return [l["name"] for l in photo["exp"]["labels"]
                if (l["confidence"] >= self.printed_threshold and l["name"] in self.printed_labels)
                or (l["confidence"] >= self.place_threshold and any(hint in l["name"] for hint in self.place_hints))]

    def now(self, photo, faces_allowed=False):
        if self.shows_exp(photo):
            return False
        if photo["kind"] == "screenshot":
            return self.words(photo) >= self.screenshot_words
        if photo["exp"]["filter"].get("face") and not faces_allowed:
            return False
        return bool(self.matches(photo)) or self.words(photo) >= self.photo_words

    def before(self, photo):
        """The filter until December 24, 2026 (version 1), for comparison."""
        hints = ["store", "shop", "restaurant", "cafe", "bar", "market", "poster", "sign", "menu", "museum", "gallery",
                 "boutique", "bakery", "clothing", "furniture", "building", "food"]
        used = [l["name"] for l in photo["exp"]["labels"] if l["confidence"] > 0.35][:8]
        return self.words(photo) >= 3 or any(hint in name for name in used for hint in hints)

    def rules(self):
        """Name -> rule, the current one first."""
        return {
            "Filter now": self.now,
            "Filter now, faces allowed": lambda p: self.now(p, faces_allowed=True),
            "Filter now, never without words": lambda p: self.words(p) > 0 and self.now(p),
            "Filter before (version 1)": self.before,
        }


# MARK: Reading exports

def read_export(path):
    """photos.json from a .zip, its unzipped folder, or the file itself."""
    path = Path(path)
    try:
        if path.is_dir():
            data = (path / "photos.json").read_bytes()
        elif zipfile.is_zipfile(path):
            with zipfile.ZipFile(path) as archive:
                names = [n for n in archive.namelist() if n.split("/")[-1] == "photos.json" and not n.startswith("__MACOSX/")]
                if len(names) != 1:
                    raise ScoreError(f"{path.name}: expected one photos.json, found {len(names)}")
                data = archive.read(names[0])
        else:
            data = path.read_bytes()
        export = json.loads(data)
    except (OSError, ValueError) as error:
        raise ScoreError(f"{path.name}: {error}") from error
    if not isinstance(export, dict) or export.get("format") != FORMAT:
        raise ScoreError(f"{path.name}: not a photo tagging export in format {FORMAT}")
    return export


def merge(exports):
    """The photos of several (name, export), once each: the newest export's answers win. IDs restart in every export,
    so a photo is recognised by its day, words and labels, and without labels it's never taken for another."""
    names = [name for name, _ in exports]
    photos = {}
    for position, (name, export) in sorted(enumerate(exports), key=lambda e: e[1][1]["app"]["exportedAt"]):
        # Exports made on one day have the same file name.
        prefix = "" if len(exports) == 1 else f"{name}/" if names.count(name) == 1 else f"{position + 1}:{name}/"
        for photo in export["photos"]:
            exp = photo["exp"]
            key = (photo["takenOn"], photo["kind"], json.dumps([exp["words"], exp["labels"]])) if exp["labels"] \
                else (position, photo["id"])
            photos[key] = {**photo, "id": prefix + photo["id"]}
    return list(photos.values())


def is_held_back(photo):
    """Split by day, so near-identical photos from one outing stay on the same side, and later exports split alike."""
    digest = hashlib.sha256((photo["takenOn"] or photo["id"]).encode()).digest()
    return int.from_bytes(digest[:4], "big") % 100 < CHECK_PERCENT


# MARK: Scoring

def should_read(photo):
    """True, False, or None when the person didn't say."""
    you = photo["you"]
    if you["verdict"]:
        return you["verdict"] == "keep"
    return True if any(e["status"] in ("missed", "recategorised") for e in you["experiences"]) else None


def is_filtered(photo):
    """Goes through the filter, and the export says what the filter needs to know."""
    seen = photo["exp"]["filter"]
    return photo["kind"] != "shared" and seen is not None and (photo["kind"] == "screenshot" or seen.get("face") is not None)


def score_rule(rule, photos):
    """The good photos the rule skips, and the bad ones it lets through."""
    return ([p for p in photos if should_read(p) is True and not rule(p)],
            [p for p in photos if should_read(p) is False and rule(p)])


def score_finds(photos):
    """What was wrong with the finds, as lists of (photo, text). Finds nobody corrected count as right."""
    result = {"finds": 0, "wrong": [], "category": [], "missed_filter": [], "missed_ai": [], "missed_other": []}
    for photo in photos:
        you, exp = photo["you"], photo["exp"]
        if not (should_read(photo) is not None or you["experiences"]):
            continue
        result["finds"] += len(exp["found"])
        if should_read(photo) is False:  # Every find in it is wrong, and its corrections were hidden in the app.
            result["wrong"] += [(photo, f["name"]) for f in exp["found"]]
            continue
        for item in you["experiences"]:
            if item["status"] == "notAnExperience":
                result["wrong"].append((photo, item["name"]))
            elif item["status"] == "recategorised":
                result["category"].append((photo, f"{item['name']}: {item['was']}, should be {item['category']}"))
            else:
                key = {"skipped": "missed_filter", "found": "missed_ai", "nothingFound": "missed_ai"}.get(exp["stage"], "missed_other")
                result[key].append((photo, item["name"]))
    return result


# MARK: Report

def share(part, whole):
    return f"{part} of {whole}" + (f" ({100 * part / whole:.0f}%)" if whole else "")


def report(photos, filter_, list_photos=False):
    lines = []
    filtered = [p for p in photos if is_filtered(p)]
    scored = [p for p in filtered if should_read(p) is not None]
    good = sum(should_read(p) is True for p in scored)
    bad = len(scored) - good
    lines += [f"{len(photos)} photos. For the filter: {good} to read, {bad} to filter out, "
              f"{len(filtered) - len(scored)} with no answer, {len(photos) - len(filtered)} shared or not checked.", ""]

    different = [p["id"] for p in filtered
                 if p["exp"]["filter"].get("version") == 3 and p["exp"]["filter"]["passed"] != filter_.now(p)]
    if different:
        lines += [f"Note: the filter in this checkout answers differently from the exporting app on {len(different)}: "
                  + ", ".join(different), ""]

    lines.append(f"{'FILTER':<34}{'Good photos skipped':<24}Bad photos let through")
    for name, rule in filter_.rules().items():
        skipped, passed = score_rule(rule, scored)
        lines.append(f"{name:<34}{share(len(skipped), good):<24}{share(len(passed), bad)}")
    lines.append("")

    for kind in sorted({p["kind"] for p in scored}):
        some = [p for p in scored if p["kind"] == kind]
        skipped, passed = score_rule(filter_.now, some)
        some_good = sum(should_read(p) is True for p in some)
        lines.append(f"Filter now, {kind}s only: skips {share(len(skipped), some_good)} good, "
                     f"lets through {share(len(passed), len(some) - some_good)} bad")

    finds = score_finds(photos)
    lines += ["", "FINDS (on photos with an answer or a correction)",
              f"Not an experience: {share(len(finds['wrong']), finds['finds'])}",
              f"Wrong category: {share(len(finds['category']), finds['finds'])}",
              f"Missed, filter skipped the photo: {len(finds['missed_filter'])}",
              f"Missed, the AI read the photo: {len(finds['missed_ai'])}",
              f"Missed, photo not read or not known: {len(finds['missed_other'])}"]

    reported = [p for p in photos if p["reports"]]
    if reported:
        lines += ["", f"Reported from the app, not scored: {len(reported)} photos"]

    if list_photos:
        def note(photo):
            text = " ".join(photo["you"]["notes"].split())
            return f'  Note: "{text}"' if text else ""

        skipped, passed = score_rule(filter_.now, scored)
        for title, some in (("Good photos skipped", skipped), ("Bad photos let through", passed)):
            lines += ["", title.upper()]
            lines += [f"  {p['id']} {p['kind']}, {filter_.words(p)} words, "
                      f"{'a face, ' if p['exp']['filter'].get('face') else ''}matching labels: "
                      f"{', '.join(filter_.matches(p)) or 'none'}{note(p)}" for p in some]
        for key, title in (("wrong", "Not an experience"), ("category", "Wrong category"), ("missed_filter", "Missed by the filter"),
                           ("missed_ai", "Missed by the AI"), ("missed_other", "Missed, not read or not known")):
            lines += ["", title.upper()]
            lines += [f"  {p['id']} {text}{note(p)}" for p, text in finds[key]]
        lines += ["", "REPORTED FROM THE APP"]
        for p in reported:
            lines += [" ".join(["  " + p["id"], r["reason"] + ":", *r["details"].split()]) for r in p["reports"]]
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("exports", nargs="+")
    parser.add_argument("--part", choices=["all", "tune", "check"], default="all")
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args(argv)
    try:
        filter_ = Filter(PHOTO_FILTER.read_text(encoding="utf-8"))
        photos = merge([(Path(p).name, read_export(p)) for p in args.exports])
    except ScoreError as error:
        sys.exit(f"error: {error}")
    if args.part != "all":
        photos = [p for p in photos if is_held_back(p) == (args.part == "check")]
    print(report(photos, filter_, args.list))


if __name__ == "__main__":
    main()
