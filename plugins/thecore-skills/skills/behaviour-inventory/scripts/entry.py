#!/usr/bin/env python3
"""Edit one entry of an ATOM's docs/BEHAVIOUR_INVENTORY.md (run from the ATOM's root).

  entry.py confirm SET-027 test/setting_model_test.rb < paragraph.md
      table row -> "confirmed" with the test file; the **SET-027 ...** paragraph -> stdin
  entry.py delete SET-016 [SET-017 ...]
      removes each id's table row and paragraph (the code went; ids are never reused)

The paragraph on stdin starts with "**<id> <title>.**", like every entry. Exits non-zero, writing
nothing, when an id has no row or no paragraph.
"""
import re
import sys

PATH = 'docs/BEHAVIOUR_INVENTORY.md'


def row_re(eid):
    return re.compile(r"^\| %s \| ([^|]+?) \|[^\n]*\n" % re.escape(eid), re.M)


def para_re(eid):
    # The paragraph: from its bold id to the blank line (or end of file) that closes it.
    return re.compile(r"^\*\*%s [^\n]*(?:\n[^\n]+)*\n?(?:\n|\Z)" % re.escape(eid), re.M)


def find(regex, text, eid, what):
    match = regex.search(text)
    if not match:
        sys.exit(f"{eid}: no {what} in {PATH}")
    return match


def confirm(text, eid, test):
    para = sys.stdin.read().strip()
    if not para.startswith(f"**{eid} "):
        sys.exit(f"stdin must start with **{eid} <title>.**")
    row = find(row_re(eid), text, eid, 'table row')
    text = text[:row.start()] + f"| {eid} | {row.group(1)} | confirmed | `{test}` |\n" + text[row.end():]
    old = find(para_re(eid), text, eid, 'paragraph')
    return text[:old.start()] + para + "\n\n" + text[old.end():]


def delete(text, eids):
    for eid in eids:
        row = find(row_re(eid), text, eid, 'table row')
        text = text[:row.start()] + text[row.end():]
        old = find(para_re(eid), text, eid, 'paragraph')
        text = text[:old.start()] + text[old.end():]
    return text


def main(argv):
    if len(argv) >= 3 and argv[0] == 'confirm':
        action = lambda text: confirm(text, argv[1], argv[2])
    elif len(argv) >= 2 and argv[0] == 'delete':
        action = lambda text: delete(text, argv[1:])
    else:
        sys.exit(__doc__)
    with open(PATH) as f:
        text = f.read()
    new = action(text)
    with open(PATH, 'w') as f:
        f.write(new)


if __name__ == '__main__':
    main(sys.argv[1:])
