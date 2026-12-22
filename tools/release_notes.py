#!/usr/bin/env python3
from pathlib import Path
import re
import sys

if len(sys.argv) != 2 or not (tag := re.fullmatch(r'v([0-9]+\.[0-9]+\.[0-9]+)-stable', sys.argv[1])):
    sys.exit('Expected a tag in the form vX.Y.Z-stable')

version = tag.group(1)
changelog = Path('docs/changelog.md').read_text(encoding='utf-8')
sections = re.split(r'^##[ \t]+', changelog, flags=re.MULTILINE)
notes = []
for section in sections[1:]:
    heading, _, body = section.partition('\n')
    if heading.split(' - ', 1)[0].strip() == version:
        notes.append(body.strip())

if len(notes) != 1 or not notes[0]:
    sys.exit(f'Expected one non-empty section for {version} in docs/changelog.md')

print(notes[0])
