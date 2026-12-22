"""Tests for retry_no_runner.py."""
import unittest

from retry_no_runner import latest_like, reason_to_leave

RUN = {"id": 7, "event": "pull_request", "head_sha": "abc"}
CHOSE = {"id": 1, "name": "Choose", "conclusion": "success", "steps": [{}]}
NO_MAC = {"id": 2, "name": "Test", "conclusion": "cancelled", "steps": []}
MESSAGES = {2: ["The job was not acquired by Runner of type hosted even after multiple attempts"]}
PULLS = [{"head": {"sha": "abc"}}]


class ReasonToLeaveTests(unittest.TestCase):
    def test_retries_when_no_mac_was_free(self):
        self.assertIsNone(reason_to_leave(RUN, [CHOSE, NO_MAC], MESSAGES, 7, PULLS))
        self.assertIsNone(reason_to_leave(dict(RUN, event="push"), [NO_MAC], MESSAGES, 7, []))

    def test_leaves_real_failures_and_cancelled_runs(self):
        failed = dict(NO_MAC, conclusion="failure", steps=[{}])
        self.assertIn("another reason", reason_to_leave(RUN, [failed], MESSAGES, 7, PULLS))
        self.assertIn("another reason", reason_to_leave(RUN, [NO_MAC], {2: ["Canceled by a newer run"]}, 7, PULLS))
        also_failed = dict(CHOSE, conclusion="failure")
        self.assertIn("another reason", reason_to_leave(RUN, [NO_MAC, also_failed], {**MESSAGES, 1: []}, 7, PULLS))

    def test_runs_that_share_a_concurrency_group(self):
        push, by_hand, pull = ({"id": i, "event": e} for i, e in ((1, "push"), (2, "workflow_dispatch"), (3, "pull_request")))
        self.assertEqual(latest_like(push, [push, by_hand, pull]), 2)
        self.assertEqual(latest_like(pull, [push, by_hand, pull]), 3)

    def test_leaves_runs_nobody_needs_any_more(self):
        self.assertIn("newer run", reason_to_leave(RUN, [NO_MAC], MESSAGES, 8, PULLS))
        self.assertIn("closed", reason_to_leave(RUN, [NO_MAC], MESSAGES, 7, []))
        self.assertIn("closed", reason_to_leave(RUN, [NO_MAC], MESSAGES, 7, [{"head": {"sha": "new"}}]))


if __name__ == "__main__":
    unittest.main()
