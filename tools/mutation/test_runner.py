#!/usr/bin/env python3
"""Checks the mutation runner without invoking the Odin compiler."""

import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runner


class SnippetApplication(unittest.TestCase):
    def test_replaces_one_unique_span(self):
        text = "alpha\nkeep\nomega\n"
        got = runner.apply_snippet(text, "keep\n", "changed\n")
        self.assertEqual(got, "alpha\nchanged\nomega\n")

    def test_missing_and_ambiguous_are_refused(self):
        with self.assertRaises(ValueError):
            runner.apply_snippet("none\n", "keep\n", "x\n")
        with self.assertRaises(ValueError):
            runner.apply_snippet("keep\nkeep\n", "keep\n", "x\n")

    def test_manifest_snippets_are_unique_in_this_tree(self):
        root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        known = runner.MUTANTS[0]
        examined = []
        real_status = runner.snippet_status

        def spy(text, old):
            examined.append(old)
            return real_status(text, old)

        runner.snippet_status = spy
        try:
            errors = runner.check_manifest(root)
        finally:
            runner.snippet_status = real_status
        # A stub that returns [] never asks whether a snippet is unique.
        self.assertIn(known["old"], examined)
        self.assertEqual(
            [spec["id"] for spec in runner.MUTANTS if spec["old"] == known["old"]],
            [known["id"]],
        )
        self.assertFalse(any(err.split(" ", 1)[0] == known["id"] for err in errors))
        self.assertEqual(errors, [])

        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, known["file"])
            os.makedirs(os.path.dirname(path))
            with open(os.path.join(root, known["file"]), encoding="utf-8", newline="") as fh:
                text = fh.read()
            duplicated = text + known["old"]
            status = real_status(duplicated, known["old"])
            self.assertNotEqual(status, "ok")
            self.assertTrue(status.startswith("ambiguous:"), status)
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(duplicated)
            duplicated_errors = runner.check_manifest(tmp)
        self.assertIn(known["id"] + " " + status, duplicated_errors)


class Classification(unittest.TestCase):
    def test_compile_failure_is_not_a_kill(self):
        self.assertEqual(runner.classify(1, None, "file.odin(1:1) Error: nope\n", False, False), "compile_failure")

    def test_failed_tests_are_killed(self):
        text = "Starting test runner with 1 threads.\nFinished 4 tests in 1ms. 1 failed.\n"
        self.assertEqual(runner.classify(0, 1, text, False, False), "killed")

    def test_pass_with_tests_is_survival(self):
        text = "Starting test runner with 1 threads.\nFinished 4 tests in 1ms. All tests were successful.\n"
        self.assertEqual(runner.classify(0, 0, text, False, False), "survived")

    def test_skip_on_a_mount_suite_is_not_execution(self):
        text = "Starting test runner with 1 threads.\nskipped: cannot mount\nFinished 1 tests in 1ms. All tests were successful.\n"
        self.assertEqual(runner.classify(0, 0, text, False, True), "not_executed")

    def test_zero_tests_are_not_coverage(self):
        self.assertEqual(runner.classify(0, 0, "Starting test runner with 1 threads.\n", False, False), "not_executed")

    def test_timeout_and_unshare_are_not_kills(self):
        self.assertEqual(runner.classify(0, None, "", True, True), "timeout")
        self.assertEqual(runner.classify(0, 1, "unshare: unshare failed\n", False, True), "harness_error")


class Restoration(unittest.TestCase):
    def test_original_bytes_return_after_a_crash(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "sample.odin")
            original = "package reclaim\nkeep\n"
            changed = "package reclaim\nchanged\n"
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(original)
            try:
                with open(path, "w", encoding="utf-8", newline="") as fh:
                    fh.write(runner.apply_snippet(original, "keep\n", "changed\n"))
                with open(path, encoding="utf-8", newline="") as fh:
                    self.assertEqual(fh.read(), changed)
                raise RuntimeError("test command failed")
            except RuntimeError:
                runner.restore(path, original)
            with open(path, encoding="utf-8", newline="") as fh:
                self.assertEqual(fh.read(), original)


if __name__ == "__main__":
    unittest.main()
