#!/usr/bin/env python3
"""Cross-platform validation. Exit 0 only when all requested stages pass."""
from __future__ import annotations
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / 'game'


def run(label: str, args: list[str], env=None, timeout=180, engine=False, require_selftest=False) -> bool:
    print(f'\n=== {label} ===', flush=True)
    try:
        result = subprocess.run(args, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, encoding='utf-8',
                                errors='replace', timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(f'[FAIL] {exc}', flush=True)
        return False
    print(result.stdout, end='')
    output = result.stdout
    ok = result.returncode == 0
    if engine and ('SCRIPT ERROR:' in output or 'Parse Error:' in output or 'Failed to load script' in output):
        ok = False
    if require_selftest and ('全部通过（' not in output or '[FAIL]' in output):
        ok = False
    print(f'[{"PASS" if ok else "FAIL"}] {label} (exit={result.returncode})', flush=True)
    return ok


def find_godot(explicit: str | None) -> str | None:
    if explicit:
        return shutil.which(explicit) or (str(Path(explicit).resolve()) if Path(explicit).is_file() else None)
    configured = os.environ.get('GODOT_BIN')
    if configured:
        return find_godot(configured)
    return shutil.which('godot4') or shutil.which('godot')


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    group = ap.add_mutually_exclusive_group()
    group.add_argument('--python-only', action='store_true')
    group.add_argument('--engine-only', action='store_true')
    ap.add_argument('--godot', help='Godot executable or use GODOT_BIN')
    ap.add_argument('--require-engine', action='store_true', help='fail instead of skip if Godot unavailable')
    a = ap.parse_args()
    checks = []
    if not a.engine_only:
        checks.append(run('Python unit tests', [sys.executable, '-m', 'unittest', 'discover', '-s', 'tests', '-v']))
        for script in ['export_data.py', 'export_moves.py']:
            checks.append(run(script + ' --check', [sys.executable, str(GAME / 'tools/pipeline' / script), '--check']))
    if not a.python_only:
        godot = find_godot(a.godot)
        if not godot:
            print('\n[SKIP] Godot executable not found. Game runtime NOT verified.')
            if a.require_engine or a.engine_only or a.godot:
                checks.append(False)
        else:
            # Test a copy with a unique application name, avoiding even the normal save folder.
            with tempfile.TemporaryDirectory(prefix='colonycamp-check-') as tmp:
                test_root = Path(tmp)
                test_game = test_root / 'game'
                shutil.copytree(GAME, test_game, ignore=shutil.ignore_patterns('.godot', '__pycache__', '*.pyc'))
                cfg = test_game / 'project.godot'
                cfg.write_text(cfg.read_text(encoding='utf-8').replace('config/name="ColonyCamp"',
                    'config/name="ColonyCampValidation"\nconfig/use_custom_user_dir=true\nconfig/custom_user_dir_name="ColonyCampValidation_' + test_root.name + '"'), encoding='utf-8')
                env = os.environ.copy()
                env['XDG_DATA_HOME'] = str(test_root / 'userdata')
                env['XDG_CONFIG_HOME'] = str(test_root / 'config')
                env['APPDATA'] = str(test_root / 'userdata')
                env['PYTHONIOENCODING'] = 'utf-8'
                prefix = [godot, '--headless', '--path', str(test_game)]
                ok = run('Godot import / script scan', prefix + ['--editor', '--import'], env, timeout=240, engine=True)
                checks.append(ok)
                if ok:
                    checks.append(run('Godot gameplay selftest', prefix + ['--', '--selftest'], env, timeout=240, engine=True, require_selftest=True))
                    checks.append(run('Godot fresh-scene smoke test', prefix + ['--quit-after', '120', '--', '--new'], env, timeout=180, engine=True))
    print('\nValidation:', 'PASS' if all(checks) else 'FAIL', f'({sum(checks)}/{len(checks)} executed stages passed)')
    return 0 if all(checks) else 1

if __name__ == '__main__':
    raise SystemExit(main())
