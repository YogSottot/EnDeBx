#!/usr/bin/env python3
import re
import shlex
import subprocess
import tempfile
from pathlib import Path

repo = Path(__file__).resolve().parents[2]
script = (repo / 'update_menu.sh').read_text()
actions = (repo / 'vm_menu/bash_scripts/actions.sh').read_text()


def function(text, name):
    return re.search(r'^' + name + r'\(\)\s*\{.*?^\}', text, re.M | re.S).group()


def run(body):
    return subprocess.check_output(['bash', '-euo', 'pipefail', '-c', body], text=True)


with tempfile.TemporaryDirectory(prefix='endebx-releases-') as directory:
    base = Path(directory)
    os_release = base / 'os-release'
    selection = function(script, 'menu_release_info').replace('/etc/os-release', shlex.quote(str(os_release)))
    fixture = '''
readonly REPO_URL=https://github.com/YogSottot/EnDeBx.git
declare -A LAST_SUPPORTED_MENU_TAG=([debian:12]="v1.4.3-stable" [astra:1.8]="v1.4.2-stable")
timeout() { shift; "$@"; }
git() {
    [[ "$*" != *github.com* ]] || return 1
    printf 'hash\\trefs/tags/%s\\n' v1.4.2-stable v1.4.3-stable v1.9.0-stable v1.10.0-stable v2.0.0-rc1
}
'''
    for distro, version, expected, limit in [
        ('debian', '12', 'v1.4.3-stable', 'v1.4.3-stable'),
        ('debian', '13', 'v1.10.0-stable', ''),
        ('ubuntu', '24.04', 'v1.10.0-stable', ''),
        ('ubuntu', '26.04', 'v1.10.0-stable', ''),
        ('astra', '1.8.3', 'v1.4.2-stable', 'v1.4.2-stable'),
        ('other', '99', 'v1.10.0-stable', ''),
    ]:
        os_release.write_text(f'ID={distro}\nVERSION_ID={version}\n')
        assert run(fixture + selection + '\nmenu_release_info') == f'{expected}\n{limit}\n'
    os_release.write_text('ID=debian\nVERSION_ID=12\n')
    run(fixture + selection + '\nLAST_SUPPORTED_MENU_TAG[debian:12]=missing\nif menu_release_info; then exit 1; fi')
    run(fixture + selection + '\ngit() { return 1; }; if menu_release_info; then exit 1; fi')
    run(fixture + selection + '\nLAST_SUPPORTED_MENU_TAG[debian:12]=""\ngit() { printf "hash\\trefs/tags/v2.0.0-rc1\\n"; }; if menu_release_info; then exit 1; fi')

    # Real repository: a post-release commit must never appear in the clone.
    source = base / 'source'
    run(f'git init -q --initial-branch=main {shlex.quote(str(source))}')
    (source / 'vm_menu').mkdir()
    menu = source / 'vm_menu/menu.sh'
    menu.write_text('release\n')
    git_prefix = f'git -C {shlex.quote(str(source))}'
    run(f'{git_prefix} add .\n{git_prefix} -c user.name=Test -c user.email=test@example.invalid commit -qm release\n{git_prefix} tag v1.0.0-stable')
    menu.write_text('unreleased\n')
    run(f'{git_prefix} add .\n{git_prefix} -c user.name=Test -c user.email=test@example.invalid commit -qm unreleased')
    clone = base / 'clone'
    run(function(script, 'endebx_clone') + f'\nendebx_clone v1.0.0-stable {shlex.quote(str(clone))} vm_menu file://{source}')
    assert (clone / 'vm_menu/menu.sh').read_text() == 'release\n'

    check = function(actions, 'action_check_new_version_menu').replace('/tmp/', str(base) + '/')
    updater = base / 'fixture.sh'
    updater.write_text("printf '%s\\n' v1.4.3-stable v1.4.3-stable\n")
    setup = f'''
BS_REPOSITORY_URL_FILE_VERSION=unused
BS_REPOSITORY_URL=unused
BS_URL_SCRIPT_UPDATE_MENU=unused
BS_BRANCH_UPDATE_MENU=main
BS_CHECK_UPDATE_MENU_MINUTES=60
endebx_download() {{ cp {shlex.quote(str(updater))} "$4"; }}
'''
    for current, has_update in [('1.4.2', True), ('1.4.3', False), ('1.5.0', False)]:
        run(setup + check + f'\nBS_VERSION_MENU={current}\naction_check_new_version_menu')
        assert (base / 'new_version_menu.tmp').exists() == has_update
        assert 'v1.4.3-stable' in (base / 'menu_support_ended.tmp').read_text()
    (base / 'menu_release_info.tmp').unlink()
    updater.write_text("printf '%s\\n' v1.4.3-stable ''\n")
    run(setup + check + '\nBS_VERSION_MENU=1.4.3\naction_check_new_version_menu')
    assert not (base / 'menu_support_ended.tmp').exists()
    (base / 'menu_release_info.tmp').unlink()
    updater.write_text('exit 1\n')
    run(setup + check + '\nBS_VERSION_MENU=1.4.2\nif action_check_new_version_menu; then exit 1; fi')
    assert not (base / 'menu_release_info.tmp').exists()
    assert not (base / 'new_version_menu.tmp').exists()

print('PASS: release selection, OS limits, mirrors, tagged clone and menu notices')
