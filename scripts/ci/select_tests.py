#!/usr/bin/env python3
"""Picks the unit and UI tests a pull request can affect, so CI runs only those.

  select_tests.py select --base HEAD^1 [--args-file F]   which tests does base..HEAD affect?
  select_tests.py select --all [--args-file F]           every test (pushes to main)
  select_tests.py explain Exp/Features/Todo/TodoTab.swift ...   the same, for files you name
  select_tests.py verify --args-file F < tests.json      did every selected test really run?

How a test is matched to the code it covers:
  * Swift declarations (a view, a service, one colour in the theme) are linked by the names they use,
    and links are followed all the way. Only declarations whose code changed count, not whole files.
  * A unit test suite covers what its code names.
  * A UI test covers the pages it opens, listed in ui-test-pages.json, and what those pages use.
    One page linking to another doesn't count: a test covers a page only if it opens it.
  * Exp/App is used by everything, so changing it runs everything. Other files are linked only to the
    parts of AppModel and Preferences that they use, not to every service AppModel holds.

When in doubt it runs more: project settings, fonts, files it can't place and UI tests with no entry
in ui-test-pages.json. Base and head are both read, so removed code and deleted files count too.
"""
from __future__ import annotations

import argparse
import io
import json
import os
import re
import subprocess
import sys
import tarfile
from collections import defaultdict

APP_DIRS = ("Exp/", "Shared/")
HUB = "Exp/App/"
TEST_TARGETS = ("ExpTests", "ExpUITests")
PAGES_FILE = "scripts/ci/ui-test-pages.json"
ASSETS = "Exp/Resources/Assets.xcassets/"
# Built, but no test runs them. (A change here still builds the app.)
BUILD_ONLY = ("ShareExtension/",)
# Not part of the app or of how CI builds it.
IGNORED = re.compile(r"^(docs/|[^/]+\.md$|\.gitignore$|LICENSE|\.github/PULL_REQUEST_TEMPLATE|scripts/check\.sh$"
                     r"|\.github/dependabot\.yml$|\.github/workflows/retry-no-runner\.yml$|scripts/ci/(test_)?retry_no_runner\.py$|scripts/tagging/)")

IDENT = re.compile(r"[A-Za-z_]\w*")
TYPE_DECL = re.compile(r"\b(?:struct|class|enum|protocol|actor|typealias)\s+(?!func\b|var\b|let\b)(\w+)")
MEMBER_DECL = re.compile(r"\b(?:func|var|let|case|struct|class|enum|protocol|actor|typealias)\s+`?(\w+)")
EXTENSION = re.compile(r"\bextension\s+([\w.]+)([^{]*)")
PRIVATE = re.compile(r"\b(?:private|fileprivate)\s+(?!\()")


class ConfigError(Exception):
    pass


# MARK: Reading Swift

def strip_swift(text):
    """Returns (code, raw), both as long as text. code has comments and string text blanked out but keeps
    what is inside \\( ) interpolations; raw has only the comments blanked out."""
    code, raw = list(text), list(text)
    opening = re.compile(r'(#*)("""|")')
    # Each entry is an open string (its closing delimiter and "#"s) or an open interpolation (paren depth).
    stack, i, n = [], 0, len(text)

    def blank(chars, start, end):
        for k in range(start, min(end, n)):
            if chars[k] != "\n":
                chars[k] = " "

    while i < n:
        top, start = (stack[-1] if stack else None), i
        if top and top[0] == "str":
            _, close, hashes = top
            if text.startswith(close, i):
                stack.pop()
                i += len(close)
            elif text.startswith("\\" + hashes + "(", i):
                stack.append(["code", 0])
                i += len(hashes) + 2
            elif text.startswith("\\" + hashes, i):
                i += len(hashes) + 2
            else:
                if text[i] == "\n" and '"""' not in close:  # never closed: not a string after all
                    stack.pop()
                i += 1
            blank(code, start, i)
            continue
        if text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end < 0 else end
            blank(code, start, i)
            blank(raw, start, i)
            continue
        if text.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if text.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif text.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    i += 1
            blank(code, start, i)
            blank(raw, start, i)
            continue
        quote = opening.match(text, i)
        if quote:
            stack.append(["str", quote.group(2) + quote.group(1), quote.group(1)])
            i = quote.end()
            blank(code, start, i)
            continue
        if top and text[i] == "(":
            top[1] += 1
        elif top and text[i] == ")":
            if top[1] == 0:
                stack.pop()
                blank(code, i, i + 1)
            else:
                top[1] -= 1
        i += 1
    return "".join(code), "".join(raw)


def continues(code, start, i):
    """Whether the declaration that began at start goes on after i, the end of a line or of a { } body."""
    rest = code[i:]
    ahead = rest.lstrip()
    if re.match(r"[.?=+*/%&|<>^~:,-]|(?:else|as|is)\b", ahead):
        return True
    if code[i - 1] == "}":  # on the same line: { ... }() or { ... } label: { ... }
        return bool(re.match(r"[ \t]*(?:[(\[{]|\w+[ \t]*:)", rest))
    return ahead.startswith("{") or bool(re.search(r"(?:[=+*/%&|^~:,-]|\?\?|->|\s[<>]=?|\b(?:in|as|is|await|try|return))\s*$", code[start:i]))


def spans(code):
    """Splits code into declarations: (start, brace, end) offsets. brace is None when there is no body."""
    result, depth, parens, start, brace = [], 0, 0, 0, None
    for i, ch in enumerate(code):
        if ch == "{":
            if depth == 0 and parens == 0 and brace is None:
                brace = i
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0 and parens == 0 and brace is not None and not continues(code, start, i + 1):
                result.append((start, brace, i + 1))
                start, brace = i + 1, None
        elif depth == 0 and ch in "([":
            parens += 1
        elif depth == 0 and ch in ")]":
            parens -= 1
        elif depth == 0 and parens == 0 and ch == "\n" and not continues(code, start, i) \
                and re.search(r"\b(?:let|var|typealias|case)\s", code[start:i]):
            # A property ends at the line end, unless the next line carries on.
            result.append((start, brace, i))
            start, brace = i + 1, None
    if code[start:].strip():
        result.append((start, brace, len(code)))
    return result


def blocks(code):
    """The same, as (header, body) texts."""
    return [(code[a:b], code[b + 1:c - (code[c - 1] == "}")]) if b is not None else (code[a:c], "")
            for a, b, c in spans(code)]


def names(text):
    return set(IDENT.findall(text))


class Swift:
    """What a piece of Swift declares and uses: a whole file, or one declaration of it."""

    def __init__(self, path, code, raw):
        self.path = path
        self.code = code
        self.fingerprint = " ".join(raw.split())
        self.names = names(code)
        self.strings = set(re.findall(r'"([^"\\\n]+)"', raw)) | self.names
        self.private = set()     # names only the same file can use
        self.types = set()       # types other files can name
        self.exports = set()     # top-level names other files can use
        self.added = defaultdict(set)    # type -> members this file adds to it in extensions
        self.labels = set()      # (type, label) of initializers added in extensions, such as Color(hex:)
        self.conforms = set()    # types this file adds a conformance to
        self.opaque = False      # declares an operator, which is used without a name
        self.members = defaultdict(lambda: defaultdict(set))  # type -> member -> names its declaration uses
        # Ways to use a member: ".cobalt" or "cardShadow(".
        self.used_members = set(re.findall(r"\.\s*`?([A-Za-z_]\w*)", self.code)) | set(
            re.findall(r"(?<!func )\b([A-Za-z_]\w*)\s*\(", self.code))
        self.used_labels = set(re.findall(r"\(\s*([A-Za-z_]\w*)\s*:", self.code))
        for header, body in blocks(self.code):
            extension = EXTENSION.search(header)
            if extension:
                self._read_extension(extension, header, body)
                continue
            if re.search(r"\bfunc\s+[^\w\s`]", header):
                self.opaque = True
            declared = MEMBER_DECL.search(header)
            if not declared:
                continue
            for member_header, member_body in blocks(body):
                self._read_member(declared.group(1), member_header, member_body)
            if PRIVATE.search(header[:declared.start()]):
                self.private.add(declared.group(1))
                continue
            self.exports.add(declared.group(1))
            if TYPE_DECL.search(header):
                self.types.add(declared.group(1))

    def _read_member(self, owner, header, body):
        for member in MEMBER_DECL.findall(header):
            self.members[owner][member] |= names(header) | names(body)

    def _read_extension(self, extension, header, body):
        base = extension.group(1).split(".")[0]
        self.added[base]  # noted even when it adds nothing that can be named
        # Adding a conformance changes behaviour without a name to look for.
        if ":" in extension.group(2).split(" where ")[0]:
            self.conforms.add(base)
        hidden = PRIVATE.search(header[:extension.start()])
        for member_header, member_body in blocks(body):
            self._read_member(base, member_header, member_body)
            if hidden or PRIVATE.search(member_header):
                self.private.update(MEMBER_DECL.findall(member_header))
                init = re.search(r"\binit\??\s*(?:<[^>]*>)?\s*\(\s*(\w+)", member_header)
                if init:
                    self.private.add(base if init.group(1) == "_" else init.group(1))
                continue
            self.added[base].update(MEMBER_DECL.findall(member_header))
            init = re.search(r"\binit\??\s*(?:<[^>]*>)?\s*\(\s*(\w+)", member_header)
            if init and init.group(1) != "_":
                self.labels.add((base, init.group(1)))
            elif init or re.search(r"\bsubscript\b|\bfunc\s+[^\w\s`]", member_header):
                self.exports.add(base)


def split_declarations(path, text):
    """One Swift per top-level declaration, and one per member added to a type in an extension."""
    code, raw = strip_swift(text)
    pieces = []
    for start, brace, end in spans(code):
        header = code[start:end if brace is None else brace]
        extension = EXTENSION.search(header)
        inner = spans(code[brace + 1:end - 1]) if extension and brace is not None else []
        if not inner:
            pieces.append(Swift(path, code[start:end], raw[start:end]))
            continue
        for a, _, c in inner:
            a, c = brace + 1 + a, brace + 1 + c
            pieces.append(Swift(path, *(t[start:brace + 1] + t[a:c] + "}" for t in (code, raw))))
    return pieces


# MARK: The project at one commit

class Project:
    """The Swift files of one commit, and which of them each test covers."""

    def __init__(self, files, config):
        """files: path -> text, for every .swift file."""
        self.pages = set(config["pages"])
        self.opens = config["tests"]
        self.swift = {p: Swift(p, *strip_swift(t)) for p, t in files.items() if not p.startswith(APP_DIRS)}
        # The app, as declarations: (path, number) -> Swift. Exp/App stays in whole files.
        self.app = {}
        for path, text in files.items():
            if path.startswith(APP_DIRS):
                pieces = [Swift(path, *strip_swift(text))] if path.startswith(HUB) else split_declarations(path, text)
                self.app.update({(path, i): piece for i, piece in enumerate(pieces)})
        self.hub = {p: f for p, f in self.app.items() if f.path.startswith(HUB)}
        self.all_types = set().union(*[f.types for f in self.app.values()])
        self.hub_types = set().union(*[f.types for f in self.hub.values()])
        self.declared_in = defaultdict(set)   # top-level name -> declarations
        self.private_in = defaultdict(set)    # (file, name) -> its private declarations
        self.extensions_of = defaultdict(set)  # the app's own types -> their extensions
        self.added_in = defaultdict(set)      # member added to an outside type -> declarations
        self.labelled_in = defaultdict(set)   # initializer label -> declarations
        self.hub_members = defaultdict(lambda: defaultdict(set))  # type in Exp/App -> member -> names used
        for path, file in self.app.items():
            for name in file.exports:
                self.declared_in[name].add(path)
            for name in file.private:
                self.private_in[file.path, name].add(path)
            for base, members in file.added.items():
                if base in self.all_types - self.hub_types:
                    self.extensions_of[base].add(path)
                else:
                    for member in members:
                        self.added_in[member].add(path)
            for base, label in file.labels:
                if base not in self.all_types:  # the app's own types are found by their name
                    self.labelled_in[label].add(path)
            if path in self.hub:
                for owner, members in file.members.items():
                    for member, used in members.items():
                        self.hub_members[owner][member] |= used
        self.opaque = {p for p, f in self.app.items() if f.opaque or f.conforms - self.all_types}
        self.tests = self._find_tests()

    def _links(self, used, members, labels):
        """Declarations outside Exp/App that code using these names depends on."""
        result = set()
        for member in members:
            result |= self.added_in.get(member, set())
        for label in labels:
            result |= self.labelled_in.get(label, set())
        seen = set()
        # (name, whether it was found inside Exp/App)
        queue = [(name, False) for name in used]
        hub_types = used & self.hub_types
        while queue:
            name, inside = queue.pop()
            if (name, inside) in seen:
                continue
            seen.add((name, inside))
            if name not in self.pages:
                result |= self.declared_in.get(name, set())
            if inside or name in members:
                for owner in hub_types:
                    queue.extend((n, True) for n in self.hub_members[owner].get(name, ()))
        return result - set(self.hub)

    def _file_links(self, file):
        links = self._links(file.names, file.used_members, file.used_labels)
        for base in file.added:  # inside an extension, other members of the same type need no dot
            links |= {p for name in file.names for p in self.added_in.get(name, ())
                      if name in self.app[p].added.get(base, ())}
        for name in file.types | file.private:
            links |= self.extensions_of[name]
        for name in file.names:
            links |= self.private_in.get((file.path, name), set())
        return links - set(self.hub)

    def _follow(self, start):
        covered, queue = set(), list(start)
        while queue:
            path = queue.pop()
            if path in covered:
                continue
            covered.add(path)
            queue.extend(self._file_links(self.app[path]))
        return covered

    def _find_tests(self):
        """Test id -> the declarations and test files it covers, or None when it isn't known (so it always runs)."""
        tests = {}
        for target in TEST_TARGETS:
            files = {p: f for p, f in self.swift.items() if p.startswith(target + "/")}
            suites = {}  # id -> (file, names its code uses)
            shared = {}  # file -> names used outside its suites
            for path, file in files.items():
                shared[path] = set()
                for header, body in blocks(file.code):
                    owner = EXTENSION.search(header) or re.search(r"\b(?:struct|class|enum|actor)\s+(\w+)", header)
                    methods = re.findall(r"\bfunc\s+(test\w*)\s*\(", body)
                    is_suite = owner and ("@Test" in body or (methods and not EXTENSION.search(header)))
                    if is_suite:
                        name = owner.group(1)
                        ids = [f"{name}/{m}" for m in methods] if target == "ExpUITests" else [name]
                        for test in ids:
                            known = suites.setdefault(f"{target}/{test}", (set(), set()))
                            known[0].add(path)
                            known[1].update(names(header) | names(body))
                    else:
                        shared[path] |= names(header) | names(body)
                        if "@Test" in header:  # a test outside any suite can only be run with its whole target
                            suites.setdefault(target, (set(), set()))[0].add(path)
                            suites[target][1].update(names(header) | names(body))
            for test, (paths, used) in suites.items():
                helpers, queue = set(), list(paths)
                while queue:  # helper files in the same test target
                    path = queue.pop()
                    if path in helpers:
                        continue
                    helpers.add(path)
                    used |= shared[path]
                    looking_for = files[path].names
                    queue.extend(p for p, f in files.items() if p not in helpers
                                 and (f.exports.union(*f.added.values())) & looking_for)
                if target == "ExpUITests":
                    opened = self.opens.get(test.split("/", 1)[1]) if "/" in test else None
                    tests[test] = None if opened is None else helpers | self._opened(opened)
                else:
                    links = set()
                    for path in helpers:
                        links |= self._links(used, files[path].used_members & used, files[path].used_labels & used)
                    tests[test] = helpers | self._follow(links)
        return tests

    def _opened(self, opened):
        start = set()
        for page in opened:
            start |= {p for p in self.declared_in.get(page, set()) if page in self.app[p].types}
        covered = self._follow(start - set(self.hub))
        if start & set(self.hub):  # The test covers the launch itself: everything Exp/App uses.
            for file in self.hub.values():
                covered |= self._follow(self._file_links(file))
        return covered

    def check_config(self):
        problems = []
        for page in sorted(self.pages):
            if page not in self.all_types:
                problems.append(f'page "{page}" is not a type in the app any more')
        known = {t.split("/", 1)[1] for t in self.tests if t.startswith("ExpUITests/")}
        for test, opened in self.opens.items():
            if test not in known:
                problems.append(f'UI test "{test}" does not exist any more')
            for page in opened:
                if page not in self.all_types:
                    problems.append(f'UI test "{test}" opens "{page}", which is not a type in the app')
        if problems:
            raise ConfigError(f"Update {PAGES_FILE}: " + "; ".join(problems))


def changed_declarations(path, base, head):
    """The declarations of an app file whose code differs, as (in base, in head). Comments don't count."""
    old = {k: f for k, f in base.app.items() if f.path == path}
    new = {k: f for k, f in head.app.items() if f.path == path}
    same = {f.fingerprint for f in old.values()} & {f.fingerprint for f in new.values()}
    changed = [{k for k, f in side.items() if f.fingerprint not in same} for side in (old, new)]
    for keys, side in zip(changed, (old, new)):
        for key in list(keys):
            piece = side[key]
            named = piece.exports or piece.private or piece.labels or piece.conforms or any(piece.added.values())
            if not named and "#Preview" not in piece.code:
                return set(old), set(new)  # can't tell what this belongs to: count the whole file
    return tuple(changed)


# MARK: Selecting

class Selection:
    def __init__(self, mode, tests=(), reasons=None, skipped=(), why=""):
        self.mode = mode          # all, some, build (nothing to run, but it must compile), skip
        self.tests = sorted(tests)
        self.reasons = reasons or {}
        self.skipped = sorted(skipped)
        self.why = why


def select(changed, base, head, whole_files=False):
    """changed: paths that differ. base, head: Project. whole_files: count every declaration in them as changed."""
    every = set(head.tests)
    relevant = [p for p in sorted(changed) if not IGNORED.search(p)]
    if not relevant:
        return Selection("skip", skipped=every, why="Only documentation changed.")

    reasons = defaultdict(list)
    for path in relevant:
        if path.startswith(BUILD_ONLY):
            continue
        if path == PAGES_FILE:
            for test in every:
                name = test.split("/", 1)[-1]
                if base.opens.get(name) != head.opens.get(name):
                    reasons[test].append(path)
            continue
        targets = [{path}, {path}]  # what changed, in base and in head
        if path.startswith(ASSETS) and re.search(r"/([^/]+)\.(?:imageset|colorset|symbolset|dataset)/", path):
            asset = re.search(r"/([^/]+)\.(?:imageset|colorset|symbolset|dataset)/", path).group(1)
            spellings = {asset, asset[0].lower() + asset[1:]}
            targets = [{k for k, f in project.app.items() if f.strings & spellings} for project in (base, head)]
            if not any(targets):
                return Selection("all", every, why=f"`{path}` changed, and no code names it.")
        elif not (path.endswith(".swift") and path.startswith(APP_DIRS + tuple(t + "/" for t in TEST_TARGETS))):
            return Selection("all", every, why=f"`{path}` can affect every test.")
        elif path.startswith(HUB):
            return Selection("all", every, why=f"`{path}` is used by the whole app.")
        elif path.startswith(APP_DIRS):
            if whole_files:
                targets = [{k for k, f in p.app.items() if f.path == path} for p in (base, head)]
            else:
                targets = changed_declarations(path, base, head)
        for project, keys in zip((base, head), targets):
            if any(project.app[k].path.startswith(HUB) for k in keys if k in project.app):
                return Selection("all", every, why=f"`{path}` is used by the whole app.")
            if keys & project.opaque:
                return Selection("all", every, why=f"`{path}` changes behaviour that can't be traced by name.")
        for test in every:
            for project, keys in zip((base, head), targets):
                covered = project.tests.get(test, set())
                if covered is None:
                    if project is base and head.tests[test] is not None:
                        continue
                    reason = f"not listed in {PAGES_FILE}, so it always runs"
                elif covered & keys:
                    reason = path
                else:
                    continue
                if reason not in reasons[test]:
                    reasons[test].append(reason)
    chosen = {t for t in every if reasons.get(t)}
    if not chosen:
        return Selection("build", skipped=every, why="No test covers these changes, so CI only checks that everything builds.")
    if chosen == every:
        return Selection("all", every, why="These changes affect every test.")
    return Selection("some", chosen, reasons, every - chosen)


# MARK: Git and output

def git(*args):
    return subprocess.run(("git",) + args, check=True, stdout=subprocess.PIPE).stdout


def load(ref, config):
    listing = git("ls-tree", "-r", "-z", "--name-only", ref).decode().split("\0")
    wanted = [p for p in listing if p.endswith(".swift")
              and p.startswith(APP_DIRS + tuple(t + "/" for t in TEST_TARGETS))]
    with tarfile.open(fileobj=io.BytesIO(git("archive", ref, "--", *wanted))) as archive:
        return Project({p: archive.extractfile(p).read().decode() for p in wanted}, config)


def changed_files(base, head):
    # Without rename detection a moved file is one deletion and one addition, which is what we want.
    return [p for p in git("diff", "--no-renames", "--name-only", "-z", base, head).decode().split("\0") if p]


def summary(selection, changed):
    total = len(selection.tests) + len(selection.skipped)
    titles = {"all": f"Running all {total} tests and suites",
              "some": f"Running {len(selection.tests)} of {total} tests and suites",
              "build": "Building only, no tests to run", "skip": "Nothing to build or test"}
    lines = [f"### {titles[selection.mode]}", ""]
    if selection.why:
        lines += [selection.why, ""]
    if selection.mode == "some":
        lines += ["| Running | Because of |", "| --- | --- |"]
        for test in selection.tests:
            because = [r if r.startswith("not listed") else f"`{r}`" for r in selection.reasons[test]]
            more = f" and {len(because) - 3} more" if len(because) > 3 else ""
            lines.append(f"| `{test}` | {', '.join(because[:3])}{more} |")
        lines += ["", "Not affected, so not run: " + ", ".join(f"`{t}`" for t in selection.skipped) + "."]
    if changed is not None:
        lines += ["", f"{len(changed)} changed file{'' if len(changed) == 1 else 's'}."]
    return "\n".join(lines) + "\n"


def report(selection, changed, args_file):
    text = summary(selection, changed)
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(text)
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write(f"mode={selection.mode}\n")
    if args_file:
        with open(args_file, "w") as f:
            f.writelines(f"-only-testing:{t}\n" for t in selection.tests)


def tests_that_ran(results):
    """Ids such as ExpTests/DigestTests/digestLabels, from `xcresulttool get test-results tests`."""
    ran = set()

    def visit(node, bundle):
        kind = node.get("nodeType", "")
        if kind.lower().endswith("test bundle"):
            bundle = node["name"]
        if kind == "Test Case" and node.get("result") not in (None, "Skipped"):
            ran.add(f"{bundle}/" + re.sub(r"\(.*\)$", "", node.get("nodeIdentifier", node["name"])))
        for child in node.get("children", []):
            visit(child, bundle)

    for node in results.get("testNodes", []):
        visit(node, None)
    return ran


def retried_tests(results):
    """Tests with a failed try, in a run that passed: worth a look, though they don't fail it."""
    retried = []

    def failed_try(node):
        return (node.get("nodeType") in ("Repetition", "Test Case Run") and node.get("result") == "Failed"
                or any(failed_try(child) for child in node.get("children", [])))

    def visit(node):
        if node.get("nodeType") == "Test Case":
            if failed_try(node):
                retried.append(node.get("nodeIdentifier", node["name"]))
            return
        for child in node.get("children", []):
            visit(child)

    for node in results.get("testNodes", []):
        visit(node)
    return retried


def missing_tests(selected, ran):
    return [t for t in selected if not any(r == t or r.startswith(t + "/") for r in ran)]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    choose = commands.add_parser("select")
    choose.add_argument("--base")
    choose.add_argument("--head", default="HEAD")
    choose.add_argument("--all", action="store_true")
    choose.add_argument("--args-file")
    explain = commands.add_parser("explain")
    explain.add_argument("files", nargs="+")
    verify = commands.add_parser("verify")
    verify.add_argument("--args-file", required=True)
    options = parser.parse_args()

    if options.command == "verify":
        with open(options.args_file) as f:
            selected = [line.strip().split(":", 1)[1] for line in f if line.strip()]
        results = json.load(sys.stdin)
        for test in retried_tests(results):
            print(f"::warning title=Flaky test::{test} failed, then passed on its second try.")
        ran = tests_that_ran(results)
        missing = missing_tests(selected, ran)
        if missing:
            sys.exit("::error::Selected but did not run: " + ", ".join(missing))
        print(f"All {len(selected)} selected tests and suites ran ({len(ran)} tests).")
        return

    os.chdir(git("rev-parse", "--show-toplevel").decode().strip())
    head_ref = getattr(options, "head", "HEAD")
    config = json.loads(git("show", f"{head_ref}:{PAGES_FILE}"))
    head = load(head_ref, config)
    try:
        head.check_config()
    except ConfigError as error:
        sys.exit(f"::error file={PAGES_FILE}::{error}")
    if options.command == "explain":
        print(summary(select(options.files, head, head, whole_files=True), options.files))
    elif options.all:
        report(Selection("all", head.tests, why="Every test runs here."), None, options.args_file)
    elif options.base:
        changed = changed_files(options.base, options.head)
        try:
            base_config = json.loads(git("show", f"{options.base}:{PAGES_FILE}"))
        except subprocess.CalledProcessError:  # base is older than this file
            base_config = config
        report(select(changed, load(options.base, base_config), head), changed, options.args_file)
    else:
        parser.error("select needs --base or --all")


if __name__ == "__main__":
    main()
