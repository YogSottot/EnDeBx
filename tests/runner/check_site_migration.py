"""Exercise the production permission helper on local files without root."""

import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import patch

repo = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(repo / "vm_menu/helpers"))
import site_permissions as policy


def mode(path):
    return path.stat().st_mode & 0o7777


def record_owner(fd, uid, gid):
    owners[Path(os.readlink(f"/proc/self/fd/{fd}"))] = (uid, gid)


with TemporaryDirectory() as work:
    prefix = Path(work) / "sites"
    configs = Path(work) / "nginx"
    configs.mkdir()
    home = prefix / "html"
    default = home / "default"
    other = prefix / "alice"
    full = other / "full.test"
    link = other / "link.test"
    unrelated = prefix / "bob"
    outside = Path(work) / "outside"
    for root in (default, full, link, unrelated / "other", outside):
        root.mkdir(parents=True)
    for path in (home, other, unrelated):
        path.chmod(0o750)
    (link / "bitrix").symlink_to(full / "bitrix")
    (other / "redirect.test").symlink_to(outside)
    for root in (full, link, other / "redirect.test", outside):
        (configs / (root.name + ".conf")).write_text(f'    set $docroot "{root}";\n' * 2)

    for path in policy.PRIVATE_FILES:
        secret = full / path
        secret.parent.mkdir(exist_ok=True, parents=True)
        secret.write_text("unchanged")
        secret.chmod(0o664)
    public = full / "index.php"
    public.touch()
    public.chmod(0o644)
    target = outside / ".env"
    target.touch()
    target.chmod(0o644)
    (default / ".env").symlink_to(target)
    (default / "bitrix").mkdir()
    (default / "bitrix/php_interface").symlink_to(outside)
    (outside / "dbconn.php").touch()
    (outside / "dbconn.php").chmod(0o644)
    os.link(target, default / "bitrix/.settings.php")
    owners = {}
    uid = os.getuid() or 1234
    groups = {"www-data": 33, "alice": 1234, "bob": 1235}
    args = ["site_permissions.py", str(prefix), str(home), "www-data", "www-data"]
    with patch.object(policy.pwd, "getpwnam", return_value=SimpleNamespace(pw_uid=uid)), \
            patch.object(policy.grp, "getgrnam", side_effect=lambda name: SimpleNamespace(gr_gid=groups[name])), \
            patch.object(os, "fchown", side_effect=record_owner):
        with patch.object(sys, "argv", args + ["--site", str(default)]):
            policy.main()
        assert mode(home) == 0o710 and mode(other) == 0o750
        home.chmod(0o775)
        with patch.object(sys, "argv", args + ["--update", str(default), str(configs)]):
            policy.main()
            policy.main()
    assert mode(home) == mode(other) == 0o710
    assert owners[home] == owners[other] == (uid, 33)
    assert mode(unrelated) == 0o750 and unrelated not in owners
    assert mode(target) == mode(outside / "dbconn.php") == mode(public) == 0o644
    assert set(owners) == {home, other} | {full / path for path in policy.PRIVATE_FILES}
    for path in policy.PRIVATE_FILES:
        assert mode(full / path) == 0o600 and owners[full / path] == (uid, 1234)
        assert (full / path).read_text() == "unchanged"
    print("Site permission checks passed")
