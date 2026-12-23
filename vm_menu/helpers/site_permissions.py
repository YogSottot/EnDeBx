"""Apply EnDeBx permissions without walking a site's uploads or following links."""

import argparse
import errno
import grp
import os
from pathlib import Path
import pwd
import re
import stat
import sys
from contextlib import contextmanager


PRIVATE_FILES = (
    ".env",
    "bitrix/.settings.php",
    "bitrix/.settings_extra.php",
    "bitrix/license_key.php",
    "bitrix/php_interface/dbconn.php",
)
DOCROOT = re.compile(r'^\s*set\s+\$docroot\s+"(/[^"]+)"\s*;', re.MULTILINE)


@contextmanager
def directory(name, parent=None):
    fd = os.open(name, os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
    try:
        yield fd
    finally:
        os.close(fd)


def set_permissions(fd, uid, gid, mode):
    info = os.fstat(fd)
    if (info.st_uid, info.st_gid) != (uid, gid):
        os.fchown(fd, uid, gid)
    if stat.S_IMODE(info.st_mode) != mode:
        os.fchmod(fd, mode)


def protect_file(parent, path, uid, gid):
    # The site user controls every component below the home directory.
    name, _, rest = path.partition("/")
    if rest:
        with directory(name, parent) as subdir:
            protect_file(subdir, rest, uid, gid)
        return
    fd = os.open(name, os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError("expected a regular file with a single link")
        if info.st_uid not in (0, uid):
            raise ValueError("unexpected file owner")
        set_permissions(fd, uid, gid, 0o600)
    finally:
        os.close(fd)


def protect_site(root, site, uid, gid):
    # A link site's bitrix/ belongs to the full site. Never follow it as root.
    linked_core = (site / "bitrix").is_symlink()
    for path in PRIVATE_FILES:
        if linked_core and path.startswith("bitrix/"):
            continue
        try:
            protect_file(root, path, uid, gid)
        except FileNotFoundError:
            continue
        except (ValueError, OSError) as exc:
            if isinstance(exc, OSError) and exc.errno not in (errno.ENOTDIR, errno.ELOOP):
                raise
            print(f"WARNING: skipped {site / path}: {exc}", file=sys.stderr)


def apply_home(home, user, group, sites, web_gid):
    uid = pwd.getpwnam(user).pw_uid
    if uid == 0:
        raise ValueError(f"Refusing UID 0 for {home}")
    gid = grp.getgrnam(group).gr_gid
    with directory(home) as home_fd:
        if os.fstat(home_fd).st_uid not in (0, uid):
            raise ValueError(f"Unexpected owner of {home}, expected {user}")
        set_permissions(home_fd, uid, web_gid, 0o710)
        print(f"Site home {home} ({user}:www-data 0710)")
        for site in sorted(sites):
            with directory(site, home_fd) as root:
                protect_site(root, home / site, uid, gid)


def migrate(prefix, default_home, user, group, default_site, nginx_dir, web_gid):
    roots = {default_site}
    for config in nginx_dir.glob("*.conf"):
        roots.update(Path(p) for p in DOCROOT.findall(config.read_text(encoding="utf-8")))
    homes = {}
    for root in sorted(roots):
        home = root.parent
        if home.parent != prefix or root.name == ".." or home.name == "..":
            continue
        if root.is_symlink() or home.is_symlink() or not root.is_dir():
            print(f"WARNING: skipping missing or linked site {root}", file=sys.stderr)
            continue
        homes.setdefault(home, set()).add(root.name)
    for home, sites in homes.items():
        owner, site_group = (user, group) if home == default_home else (home.name, home.name)
        try:
            apply_home(home, owner, site_group, sites, web_gid)
        except (KeyError, ValueError) as exc:
            print(f"WARNING: skipping {home}: {exc}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("prefix", type=Path)
    parser.add_argument("home", type=Path)
    parser.add_argument("user")
    parser.add_argument("group")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--update", nargs=2, type=Path, metavar=("DEFAULT_SITE", "NGINX_DIR"))
    mode.add_argument("--site", type=Path)
    args = parser.parse_args()
    if not args.prefix.is_absolute() or args.home.parent != args.prefix or args.home.name in ("", ".."):
        parser.error("Expected a site home directly under the configured absolute prefix")
    web_gid = grp.getgrnam("www-data").gr_gid
    if args.update:
        migrate(args.prefix, args.home, args.user, args.group, *args.update, web_gid)
    else:
        if args.site and (args.site.parent != args.home or args.site.name == ".." or args.site.is_symlink()):
            parser.error("Expected a site directly under its home directory")
        args.home.mkdir(mode=0o700, parents=True, exist_ok=True)
        sites = [args.site.name] if args.site and args.site.is_dir() else []
        apply_home(args.home, args.user, args.group, sites, web_gid)


if __name__ == "__main__":
    main()
