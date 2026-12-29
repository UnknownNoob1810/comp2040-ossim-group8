"""Boundary checks for workload generation, parsing and reporting."""
import csv
from pathlib import Path
import subprocess
import sys
import tempfile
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


def simulate(workload, *options):
    return subprocess.run(["./ossim", "/dev/stdin", "--no-paging", *options],
                          input=workload, capture_output=True, text=True)


class WorkloadTests(unittest.TestCase):
    def assert_rejected(self, workload, message):
        result = simulate(workload)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(message, result.stderr)

    def test_total_cpu_can_exceed_int_range(self):
        workload = "process A\n" + "cpu 1000000000\n" * 3 + "end\n"
        result = simulate(workload, "--max-ticks", "1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ticks=1 finished=0/1", result.stdout)

    def test_directive_boundaries(self):
        comment = "#".ljust(8191) + "cpu 7"
        result = simulate(f"process A\n{comment}\ncpu 1\nend")
        self.assertIn("ticks=1 finished=1/1", result.stdout)
        oversized = "cpu 1".ljust(8191) + "cpu 7"
        self.assert_rejected(f"process A\n{oversized}\nend\n", "directive too long")
        fields = " pages=1" * 14
        self.assert_rejected(f"process A{fields} bogus\ncpu 1\nend\n", "too many fields")

    def test_names_do_not_alias_after_truncation(self):
        name = "a" * 31
        valid = f"process {name}\ncpu 1\nend\n"
        self.assertEqual(simulate(valid).returncode, 0)
        self.assert_rejected(f"process {name}X\ncpu 1\nend\n", "name too long")
        for kind, action in [("resource", "acquire"), ("semaphore", "wait")]:
            with self.subTest(kind=kind):
                self.assert_rejected(f"{kind} {name}X 1\n{valid}", "name too long")
                workload = f"{kind} {name} 1\nprocess A\n{action} {name}X\ncpu 1\nend\n"
                self.assert_rejected(workload, "name too long")

    def test_page_references(self):
        for refs in [",1", "0,,1", "0,"]:
            with self.subTest(refs=refs):
                self.assert_rejected(f"process A\ncpu 2 refs={refs}\nend\n", "empty page reference")
        self.assert_rejected("process A\ncpu 2 refs=0 refs=1\nend\n", "duplicate refs")
        long_list = "0" * 4095 + ",5"
        self.assert_rejected(f"process A\ncpu 2 refs={long_list}\nend\n", "page reference outside")


class TimelineTests(unittest.TestCase):
    def test_gantt_preserves_ticks_across_growth(self):
        workload = "process A arrive=1\ncpu 2050\nend\n"
        result = simulate(workload, "--gantt", "--max-ticks", "2051")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("[0-0] idle | [1-2050] P1 |", result.stdout)


class CsvTests(unittest.TestCase):
    @unittest.skipUnless(Path("/dev/full").is_char_device(), "requires /dev/full")
    def test_buffered_write_failure(self):
        result = simulate("process A\ncpu 1\nend\n", "--csv", "/dev/full")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("cannot write '/dev/full'", result.stderr)

    def test_process_names_round_trip(self):
        names = ["plain", "A,B", 'A"B', 'A,"B"']
        workload = "".join(f"process {name}\ncpu 1\nend\n" for name in names)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "metrics.csv"
            result = simulate(workload, "--csv", path)
            self.assertEqual(result.returncode, 0, result.stderr)
            with path.open(newline="") as stream:
                rows = list(csv.DictReader(stream))
        self.assertEqual([row["name"] for row in rows], names)
        for row in rows:
            self.assertNotIn(None, row)
            self.assertEqual(row["cpu_time"], "1")


if __name__ == "__main__":
    unittest.main()
