"""Check Swift project totals and time warm-cache aggregation on macOS.

Save .build/release/barista separately after building each revision.

    swift build -c release --product barista
    python3 Tests/usage_scaling.py /tmp/before /tmp/after
    python3 Tests/usage_scaling.py --background /tmp/before /tmp/after

The background run uses macOS taskpolicy -b on a subset of the cases.
Compare doubling times for one project. Timings are diagnostic, not CI limits.
"""
import argparse
import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile
import time


def measure(binary, root, count, projects, background):
    env = dict(os.environ, HOME=root, CFFIXED_USER_HOME=root, CODEX_HOME=root,
               CLAUDE_CONFIG_DIR=root, BARISTA_DATA_DIR=root, BARISTA_CLAUDE_APP_DIR=root / 'app')
    command = ['taskpolicy', '-b'] if background else []
    start = time.monotonic()
    report = json.loads(subprocess.check_output(
        command + [binary, 'usage', '--period', 'all', '--json'], env=env))
    elapsed = time.monotonic() - start
    period = report['periods'][0]
    assert period['totalTokens'] == 120 * count
    assert len(period['projects']) == projects
    for project in period['projects']:
        # All runs overlap, but every file contributes a distinct session.
        assert project['activeSeconds'] == 10
        assert project['days'][0]['totalTokens'] == 120 * (count // projects)
        for totals in (project, project['agents'][0], project['models'][0]):
            assert totals['sessions'] == count // projects
            assert totals['totalTokens'] == 120 * (count // projects)
    return elapsed


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('binaries', nargs='+', type=Path)
parser.add_argument('--background', action='store_true')
args = parser.parse_args()
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    cases = [(1000, 1), (10000, 1), (20000, 1)] if args.background else [
        (100, 1), (1000, 1), (5000, 100), (5000, 1), (10000, 1), (20000, 1), (40000, 1)]
    for count, projects in cases:
        files = {
            str(i): dict(offset=100, agent='codex', folder=str(root / f'p{i % projects}'),
                         runs=[[1700000000, 1700000010]],
                         buckets={f'gpt-5\x1fs{i}\x1f1699999200': [100, 20, 0, 0, 0, 1]})
            for i in range(count)
        }
        (root / 'usage-cache.json').write_text(json.dumps(dict(version=4, files=files)))
        samples = {binary: [] for binary in args.binaries}
        for _ in range(3):
            for binary in samples:
                samples[binary].append(measure(binary.resolve(), root, count, projects, args.background))
        for binary, times in samples.items():
            print(count, projects, binary, f'{statistics.median(times) * 1000:.1f} ms', flush=True)
