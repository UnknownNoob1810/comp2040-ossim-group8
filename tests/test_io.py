"""Boundary checks for workload generation, parsing and reporting."""
import subprocess
import sys
import unittest


class GeneratorTests(unittest.TestCase):
    def test_parser_limits(self):
        for option, limit in [("--prio", 10**9), ("--io-len", 10**9),
                              ("--cylinders", 10**9 + 1)]:
            with self.subTest(option=option):
                command = [sys.executable, "gen/gen_workload.py", "--procs", "1", option]
                subprocess.run(command + [str(limit)], check=True, capture_output=True)
                result = subprocess.run(command + [str(limit + 1)], capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn(option, result.stderr)
                self.assertEqual(result.stdout, "")

    def test_arrival_overflow(self):
        result = subprocess.run(
            [sys.executable, "gen/gen_workload.py", "--procs", "2", "--interarrival", "1e308"],
            capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("arrival for p2", result.stderr)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
