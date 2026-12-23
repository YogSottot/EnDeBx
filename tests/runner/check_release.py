#!/usr/bin/env python3
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[2]

with tempfile.TemporaryDirectory(prefix='endebx-release-') as directory:
    root = Path(directory) / 'work'
    root.mkdir()
    remote = Path(directory) / 'origin.git'
    mirror = Path(directory) / 'mirror.git'

    def command(*args, ok=True):
        result = subprocess.run(args, cwd=root, text=True, capture_output=True,
                                env={**os.environ, 'VERSION': '9.9.9'})
        assert (result.returncode == 0) == ok, result.stdout + result.stderr
        return result.stdout.strip()

    notes = str(repo / 'tools/release_notes.py')
    (root / 'docs').mkdir()
    changelog = root / 'docs/changelog.md'
    body = '### Добавлено\n\n- Поддержка `Ubuntu`\n\n### Исправлено\n\n- Ошибка'
    changelog.write_text(f'## unreleased\n\nNext\n\n## 1.4.40 - 2026.12.23\n\nLater\n\n'
                         f'## 1.4.4 - 2026.12.22\n\n{body}\n\n## 1.4.3\n\nPrevious\n')
    assert command('python3', notes, 'v1.4.4-stable') == body
    assert command('python3', notes, 'v1.4.3-stable') == 'Previous'
    command('python3', notes, 'v1.4.4-rc1', ok=False)
    command('python3', notes, 'v1.4.5-stable', ok=False)
    for invalid in ['## 1.4.4\n\n## 1.4.3\nPrevious', '## 1.4.4\nOne\n## 1.4.4\nTwo']:
        changelog.write_text(invalid)
        command('python3', notes, 'v1.4.4-stable', ok=False)

    command('git', 'init', '-q', '--initial-branch=main')
    command('git', 'init', '-q', '--bare', str(remote))
    command('git', 'init', '-q', '--bare', str(mirror))
    command('git', 'remote', 'add', 'origin', str(remote))
    for destination in (remote, mirror):
        command('git', 'remote', 'set-url', '--add', '--push', 'origin', str(destination))
    command('git', 'config', 'push.followTags', 'true')
    command('git', 'config', 'user.name', 'Test')
    command('git', 'config', 'user.email', 'test@example.invalid')
    (root / 'tools').mkdir()
    (root / 'vm_menu/bash_scripts').mkdir(parents=True)
    shutil.copy(repo / 'Makefile', root / 'Makefile')
    shutil.copy(repo / 'tools/release.sh', root / 'tools/release.sh')
    config = root / 'vm_menu/bash_scripts/config.sh'
    for version in ['', 'v1.4.4', '1.4', '1.04.4', '1.4.4']:
        config.write_text(f'BS_VERSION_MENU="{version}"\n')
        command('git', 'add', '.')
        command('git', 'commit', '-qm', 'fixture')
        if version != '1.4.4':
            command('make', 'release', ok=False)
    clean = config.read_text()
    config.write_text(clean + '# dirty\n')
    command('make', 'release', ok=False)
    config.write_text(clean)
    (root / 'untracked').touch()
    command('make', 'release', ok=False)
    (root / 'untracked').unlink()
    command('make', 'public_release', ok=False)
    assert command('git', 'tag') == ''
    command('make', 'release')
    assert command('git', 'cat-file', '-t', 'v1.4.4-stable') == 'tag'
    assert command('git', 'rev-parse', 'v1.4.4-stable^{}') == command('git', 'rev-parse', 'HEAD')
    command('make', 'release', ok=False)
    assert command('git', 'ls-remote', '--refs', 'origin') == ''
    command('git', 'tag', '-a', 'other', '-m', 'unrelated')
    command('git', 'switch', '-qc', 'feature')
    command('make', 'public_release', ok=False)
    command('git', 'switch', '-q', 'main')
    ref = 'refs/tags/v1.4.4-stable'
    command('git', 'push', '--no-follow-tags', str(mirror), 'HEAD~1:refs/heads/main', ref)
    expected = command('git', 'show-ref', '--verify', 'refs/heads/main', ref).replace(' ', '\t')
    command('make', 'public_release')
    for destination in (remote, mirror):
        assert command('git', 'ls-remote', '--refs', str(destination)) == expected
    command('git', 'commit', '--allow-empty', '-qm', 'after release')
    command('make', 'public_release', ok=False)
    command('git', 'tag', '-f', '-a', 'v1.4.4-stable', '-m', 'conflicting tag')
    command('make', 'public_release', ok=False)
    for destination in (remote, mirror):
        assert command('git', 'ls-remote', '--refs', str(destination)) == expected
    assert command('git', 'status', '--porcelain') == ''

print('PASS: release notes, version, annotated tag and atomic main/tag push to both destinations')
