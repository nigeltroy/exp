"""Tests for select_tests.py. Run: python3 -m unittest discover -s scripts/ci -p "test_*.py" """
import unittest

import select_tests as s

CONFIG = {
    "pages": ["PageA", "PageB", "Orphan"],
    "tests": {
        "AUITests/testA": ["PageA"],
        "BUITests/testB": ["PageB"],
        "LaunchUITests/testLaunch": ["ExpApp", "PageA"],
    },
}

FILES = {
    "Exp/App/ExpApp.swift": "struct ExpApp { let model = AppModel()\n var body: some View { PageA() } }",
    "Exp/App/AppModel.swift": """
        final class AppModel {
            let scanner = Scanner()
            func plan() { Planner.run() }
        }""",
    "Exp/Features/PageA.swift": """
        struct PageA: View {
            let model: AppModel
            // Mentions Scanner only in a comment.
            var body: some View { NavigationLink { PageB() }; Row(); model.plan() }
        }""",
    "Exp/Features/PageB.swift": 'struct PageB: View { var body: some View { Text("Row \\(Formatter.go())").foregroundStyle(.cobalt) } }',
    "Exp/Features/Orphan.swift": 'struct Orphan: View { var body: some View { Image("Lonely") } }',
    "Exp/Features/Row.swift": 'struct Row: View { var body: some View { Image("Star") } }',
    "Exp/DesignSystem/Theme.swift": "extension Color { static let cobalt = Color.blue }",
    "Exp/Services/Formatter.swift": "enum Formatter { static func go() -> String { \"\" } }",
    "Exp/Services/Planner.swift": "enum Planner { static func run() {} }",
    "Exp/Services/Scanner.swift": "final class Scanner {}",
    "ExpTests/Tests.swift": """
        struct PlannerTests { @Test func plans() { Planner.run() } }
        struct FormatterTests { @Test func formats() { _ = Formatter.go() } }""",
    "ExpUITests/AUITests.swift": "final class AUITests: XCTestCase { func testA() { help() } }",
    "ExpUITests/BUITests.swift": "final class BUITests: XCTestCase { func testB() {} }",
    "ExpUITests/LaunchUITests.swift": "final class LaunchUITests: XCTestCase { func testLaunch() {} }",
    "ExpUITests/Help.swift": "extension XCTestCase { func help() {} }",
}

A, B, LAUNCH = "ExpUITests/AUITests/testA", "ExpUITests/BUITests/testB", "ExpUITests/LaunchUITests/testLaunch"
PLANNER, FORMATTER = "ExpTests/PlannerTests", "ExpTests/FormatterTests"


def pick(*changed, base=None, head=None, base_config=CONFIG, config=CONFIG):
    """What changing these files runs. Without a head, everything in them counts as changed."""
    return s.select(changed, s.Project(base or FILES, base_config), s.Project(head or FILES, config), whole_files=not head)


def edit(path, old, new):
    assert old in FILES[path]
    return dict(FILES, **{path: FILES[path].replace(old, new)})


class SelectTests(unittest.TestCase):
    def assertPicks(self, selection, *tests):
        self.assertEqual((selection.mode, selection.tests), ("some", sorted(tests)))

    def test_a_page_runs_only_the_tests_that_open_it(self):
        self.assertPicks(pick("Exp/Features/PageB.swift"), B)
        self.assertPicks(pick("Exp/Features/PageA.swift"), A, LAUNCH)  # not B, though A links to B

    def test_shared_code_runs_the_tests_of_everything_that_uses_it(self):
        self.assertPicks(pick("Exp/Features/Row.swift"), A, LAUNCH)
        self.assertPicks(pick("Exp/DesignSystem/Theme.swift"), B)
        self.assertPicks(pick("Exp/Services/Formatter.swift"), B, FORMATTER)  # used inside a string

    def test_services_held_by_the_app_model_count_only_where_used(self):
        self.assertPicks(pick("Exp/Services/Planner.swift"), A, LAUNCH, PLANNER)
        self.assertPicks(pick("Exp/Services/Scanner.swift"), LAUNCH)

    def test_app_wide_and_unknown_files_run_everything(self):
        for path in ("Exp/App/AppModel.swift", "Exp.xcodeproj/project.pbxproj", "Config/Exp-Info.plist",
                     "Exp/Resources/Fonts/Inter.ttf", ".github/workflows/ci.yml", "something/new.txt"):
            self.assertEqual(pick(path).mode, "all", path)
            self.assertEqual(pick("docs/notes.md", path).mode, "all", path)

    def test_untested_code_is_only_built_and_docs_are_skipped(self):
        self.assertEqual(pick("Exp/Features/Orphan.swift").mode, "build")
        self.assertEqual(pick("ShareExtension/ShareViewController.swift").mode, "build")
        self.assertEqual(pick("docs/notes.md", "README.md").mode, "skip")

    def test_assets_follow_the_code_that_names_them(self):
        folder = "Exp/Resources/Assets.xcassets/"
        self.assertPicks(pick(folder + "Star.imageset/Star.svg"), A, LAUNCH)
        self.assertEqual(pick(folder + "Lonely.imageset/Lonely.svg").mode, "build")
        self.assertEqual(pick(folder + "AppIcon.appiconset/icon.png").mode, "all")
        self.assertEqual(pick(folder + "Unused.imageset/x.svg").mode, "all")

    def test_changed_tests_and_test_helpers(self):
        self.assertPicks(pick("ExpUITests/BUITests.swift"), B)
        self.assertPicks(pick("ExpUITests/Help.swift"), A)

    def test_deleted_and_moved_code_counts_where_it_used_to_be_used(self):
        head = {p: t for p, t in FILES.items() if p != "Exp/Features/Row.swift"}
        head["Exp/Features/PageA.swift"] = FILES["Exp/Features/PageA.swift"].replace("Row();", "")
        self.assertPicks(pick("Exp/Features/Row.swift", head=head), A, LAUNCH)

    def test_an_unlisted_ui_test_always_runs(self):
        head = dict(FILES, **{"ExpUITests/New.swift": "final class NewUITests: XCTestCase { func testNew() {} }"})
        base = dict(head, **{"Exp/Features/PageB.swift": "struct PageB: View {}"})
        self.assertPicks(pick("Exp/Features/PageB.swift", base=base, head=head), B, "ExpUITests/NewUITests/testNew")

    def test_changing_the_page_list_runs_the_tests_it_changed(self):
        config = {"pages": CONFIG["pages"], "tests": dict(CONFIG["tests"], **{"BUITests/testB": ["PageB", "PageA"]})}
        self.assertPicks(pick(s.PAGES_FILE, config=config), B)

    def test_only_the_changed_declaration_of_a_shared_file_counts(self):
        theme, row = "Exp/DesignSystem/Theme.swift", "Exp/Features/Row.swift"
        two = "extension Color {\n static let cobalt = Color.blue\n static let ink = Color.black\n}"
        base = dict(FILES, **{theme: two, row: FILES[row].replace('Image("Star")', "Text(x).foregroundStyle(.ink)")})
        head = dict(base, **{theme: two.replace("black", "gray")})
        self.assertPicks(pick(theme, base=base, head=head), A, LAUNCH)
        head = dict(base, **{theme: two.replace("blue", "red")})
        self.assertPicks(pick(theme, base=base, head=head), B)
        head = dict(base, **{theme: two.replace("}", " static let new = Color.red\n}")})
        self.assertEqual(pick(theme, base=base, head=head).mode, "build")

    def test_private_code_belongs_to_the_code_that_uses_it(self):
        path = "Exp/Features/Row.swift"
        base = dict(FILES, **{path: """struct Row: View { var body: some View { Part() } }
            private struct Part: View { let n = 1 }
            struct Unused { let n = 1 }"""})
        self.assertPicks(pick(path, base=base, head=dict(base, **{path: base[path].replace("n = 1", "n = 2", 1)})), A, LAUNCH)
        unused = base[path].replace("Unused { let n = 1", "Unused { let n = 2")
        self.assertEqual(pick(path, base=base, head=dict(base, **{path: unused})).mode, "build")

    def test_private_members_added_to_outside_types_count_in_their_file(self):
        path = "Exp/Features/Row.swift"
        for helper in ("private extension View { func pad() -> some View { padding(1) } }",
                       "extension View { private func pad() -> some View { padding(1) } }",
                       "private extension View { init(pad: Int) { self.init(1) } }"):
            text = "struct Row: View { var body: some View { Text(x).pad(); View(pad: 2) } }\n" + helper
            base = dict(FILES, **{path: text})
            head = dict(FILES, **{path: text.replace("(1)", "(2)")})
            self.assertPicks(pick(path, base=base, head=head), A, LAUNCH)

    def test_values_that_carry_on_to_the_next_line(self):
        path = "Exp/DesignSystem/Theme.swift"
        for value in ("=\n  Color.blue", "= Color.red\n  .opacity(blue)", "= {\n Color.red }()\n  .opacity(blue)",
                      "= Color.red ??\n  Color.blue", "= make { 1 } other: { blue }", ": Color\n  { Color.blue }"):
            text = "extension Color {\n static let ink = Color.gray\n static let cobalt " + value + "\n static let z = 1\n}"
            base, head = dict(FILES, **{path: text}), dict(FILES, **{path: text.replace("blue", "pink")})
            self.assertPicks(pick(path, base=base, head=head), B)

    def test_a_piece_with_no_name_counts_as_the_whole_file(self):
        path = "Exp/DesignSystem/Theme.swift"
        text = "extension Color {\n static let cobalt = Color.blue\n #if FLAG\n #endif\n}"
        head = dict(FILES, **{path: text.replace("FLAG", "OTHER")})
        self.assertPicks(pick(path, base=dict(FILES, **{path: text}), head=head), B)

    def test_text_counts_and_comments_do_not(self):
        path = "Exp/Features/PageB.swift"
        self.assertPicks(pick(path, head=edit(path, "Row ", "Rows ")), B)
        self.assertEqual(pick(path, head=edit(path, "struct PageB", "// Note\nstruct PageB")).mode, "build")

    def test_page_list_must_match_the_code(self):
        s.Project(FILES, CONFIG).check_config()
        for config in ({"pages": ["Gone"], "tests": {}}, {"pages": [], "tests": {"AUITests/testGone": []}},
                       {"pages": [], "tests": {"AUITests/testA": ["Gone"]}}):
            with self.assertRaises(s.ConfigError):
                s.Project(FILES, config).check_config()

    def test_outside_conformances_and_operators_run_everything(self):
        for code in ("extension Date: Sortable { }", "func <~ (a: Int, b: Int) {}"):
            head = dict(FILES, **{"Exp/Services/Odd.swift": code})
            self.assertEqual(pick("Exp/Services/Odd.swift", head=head).mode, "all", code)


class ReadingSwiftTests(unittest.TestCase):
    def test_strings_and_comments_are_not_code(self):
        code, _ = s.strip_swift('a("B \\(c("D")) E") /* F /* G */ H */ // I\n"""\nJ "K" \\(l)\n""" m #"N \\(o) \\#(p)"# q')
        self.assertEqual(s.names(code), {"a", "c", "l", "m", "p", "q"})


class VerifyTests(unittest.TestCase):
    RESULTS = {"testNodes": [{"nodeType": "Test Plan", "name": "Exp", "children": [
        {"nodeType": "Unit test bundle", "name": "ExpTests", "children": [
            {"nodeType": "Test Suite", "name": "PlannerTests", "children": [
                {"nodeType": "Test Case", "name": "plans()", "nodeIdentifier": "PlannerTests/plans()", "result": "Passed"}]}]},
        {"nodeType": "UI test bundle", "name": "ExpUITests", "children": [
            {"nodeType": "Test Case", "name": "testA()", "nodeIdentifier": "AUITests/testA()", "result": "Passed"}]}]}]}

    def test_reports_selected_tests_that_did_not_run(self):
        ran = s.tests_that_ran(self.RESULTS)
        self.assertEqual(s.missing_tests([PLANNER, A], ran), [])
        self.assertEqual(s.missing_tests([FORMATTER, A, B], ran), [FORMATTER, B])

    def test_names_tests_that_passed_only_on_the_second_try(self):
        def case(name, *tries):
            return {"nodeType": "Test Case", "name": name, "nodeIdentifier": name, "result": tries[-1],
                    "children": [{"nodeType": "Repetition", "name": "Run", "result": t} for t in tries]}
        results = {"testNodes": [{"nodeType": "Test Plan", "name": "Exp", "children": [
            case("flaky()", "Failed", "Passed"), case("good()", "Passed"),
            {"nodeType": "Test Case", "name": "each(_:)", "nodeIdentifier": "each(_:)", "result": "Passed", "children": [
                {"nodeType": "Arguments", "name": "1", "result": "Passed", "children": [
                    {"nodeType": "Test Case Run", "name": "Run 1", "result": "Failed"}]}]}]}]}
        self.assertEqual(s.retried_tests(results), ["flaky()", "each(_:)"])


if __name__ == "__main__":
    unittest.main()
