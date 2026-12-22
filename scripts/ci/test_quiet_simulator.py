import plistlib
import tempfile
import unittest

import quiet_simulator


class QuietSimulatorTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = folder.name

    def test_writes_the_file_before_the_first_boot(self):
        path = quiet_simulator.turn_off("ABC", self.root)
        self.assertEqual(path.parent.name, "com.apple.CoreSimulator.SimDevice.ABC")
        entries = plistlib.loads(path.read_bytes())
        self.assertIs(entries["com.apple.chronod"], True)
        self.assertEqual(len(entries), len(quiet_simulator.OFF), "No service is listed twice")

    def test_keeps_what_the_file_says_about_other_services(self):
        path = quiet_simulator.turn_off("ABC", self.root)
        path.write_bytes(plistlib.dumps({"com.apple.other": False, "com.apple.chronod": False}))
        quiet_simulator.turn_off("ABC", self.root)
        entries = plistlib.loads(path.read_bytes())
        self.assertIs(entries["com.apple.other"], False)
        self.assertIs(entries["com.apple.chronod"], True)

    def test_leaves_on_what_the_app_uses(self):
        for name in ["assetsd", "calaccessd", "contactsd", "modelmanagerd", "gamed", "sharingd", "assistantd"]:
            self.assertNotIn(name, quiet_simulator.OFF)


if __name__ == "__main__":
    unittest.main()
