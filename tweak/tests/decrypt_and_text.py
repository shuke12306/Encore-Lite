#!/usr/bin/env python3
"""What encore-decrypt does when something goes wrong, where hermes looks for its files, and the fonts and text of iOS 26."""
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECKS = {'encore-decrypt': (['go', 'test', 'encore-decrypt.go', 'encore-decrypt_test.go'], ROOT / 'tweak/decrypt'),
          'hermes': (['go', 'test', './internal/profileassets/', './internal/httpfile/', './internal/pins/'], ROOT / 'third_party/hermes'),
          'text of iOS 26': (['bash', ROOT / 'scripts/test_text26.sh'], ROOT)}


def main():
    def run(check):
        command, folder = CHECKS[check]
        return check, subprocess.run(command, cwd=folder, capture_output=True, text=True)
    with ThreadPoolExecutor() as pool:
        for check, result in pool.map(run, CHECKS):
            assert not result.returncode, check + '\n' + (result.stdout + result.stderr)[-2000:]
    print('%d parts: %s' % (len(CHECKS), ', '.join(CHECKS)))


if __name__ == '__main__':
    main()
