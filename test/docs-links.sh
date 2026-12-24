#!/bin/bash
# Test suite for bin/check-docs-links, the blocking link check of docs/ (thecore#57).
# Usage: bash test/docs-links.sh
# Needs git and Ruby (standard library only); no network: the Workspace guide comes from a local git
# repository built from test/fixtures/docs-links/guide, on the branch release/3.
# The check runs on the clean fixture (must pass) and on one copy of it per broken link (must fail,
# naming the page and the link).

set -euo pipefail
cd "$(dirname "$0")/.."
FIXTURES=$PWD/test/fixtures/docs-links

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
GIT=(git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false)

# The guide's repository: release/3 has the guide, `next` has one more page, `before` has none yet.
REPO=$WORK/guide-repo
cp -r "$FIXTURES/guide" "$REPO"
git -C "$REPO" init -q -b release/3
"${GIT[@]}" -C "$REPO" add -A
"${GIT[@]}" -C "$REPO" commit -qm guide
git -C "$REPO" switch -qc next
echo '# New' > "$REPO/workspace-guide/new.md"
"${GIT[@]}" -C "$REPO" add -A
"${GIT[@]}" -C "$REPO" commit -qm new
git -C "$REPO" switch -q --orphan before
"${GIT[@]}" -C "$REPO" commit -qm empty --allow-empty

GUIDE_URL=https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide

# run <exit code expected> <text expected in the output> <description> <site> [options]
run() {
  local want=$1 text=$2 desc=$3 site=$4 rc=0 out; shift 4
  out=$(bin/check-docs-links --root "$site" --guide-repo "$REPO" "$@" 2>&1) || rc=$?
  if [ "$rc" -eq "$want" ] && grep -qF -- "$text" <<< "$out"; then ok "$desc"
  else fail "$desc (exit $rc, expected $want and '$text')"; sed 's/^/    /' <<< "$out"; fi
}

# broken <description> <page> <text to append> <text expected in the output> [options]
broken() {
  local desc=$1 page=$2 line=$3 text=$4 site; shift 4
  site=$(mktemp -d -p "$WORK")
  cp -r "$FIXTURES/site/." "$site"
  printf '\n%s\n' "$line" >> "$site/$page"
  run 1 "$text" "$desc" "$site" "$@"
}

# valid <description> <page> <text to append>
valid() {
  local site; site=$(mktemp -d -p "$WORK")
  cp -r "$FIXTURES/site/." "$site"
  touch "$site/docs/page_(one).md" "$site/docs/a page.md"
  printf '\n%s\n' "$3" >> "$site/$2"
  run 0 "every link resolves" "$1" "$site"
}

echo "=== clean ==="
run 0 "every link resolves" "the clean fixture passes" "$FIXTURES/site"

echo "=== broken links between the pages ==="
broken "a missing page" docs/OTHER.md '[x](GONE.md)' 'docs/OTHER.md:9: link GONE.md'
broken "a missing page in a subfolder" docs/agents/page.md '[x](GUIDE.md)' 'docs/agents/page.md:5: link GUIDE.md'
broken "a missing anchor in the page" docs/GUIDE.md '[x](#3-three)' 'link #3-three'
broken "a missing anchor in another page" docs/GUIDE.md '[x](OTHER.md#gone)' 'link OTHER.md#gone'
broken "a missing image" docs/GUIDE.md '![x](images/gone.png)' 'link images/gone.png'
broken "a reference definition" docs/GUIDE.md '[r]: GONE.md' 'link GONE.md'
broken "an HTML link in Markdown" docs/GUIDE.md '<a href="GONE.md">x</a>' 'link GONE.md'
broken "a missing page linked from HTML" docs/GUIDE.html '<a href="GONE.html">x</a>' 'docs/GUIDE.html:11: link GONE.html'
broken "a table of contents entry without its section" docs/GUIDE.html '<a href="#9-gone">x</a>' 'link #9-gone'

broken "a file of the repository outside docs/" docs/GUIDE.md '[x](../samples/CLAUDE.md)' 'leaves docs/'
broken "a target with spaces" docs/GUIDE.md '[x](<gone page.md>)' 'link gone page.md'
broken "a target on the next line" docs/GUIDE.md $'[x](\nGONE.md)' 'link GONE.md'
broken "a reference definition on two lines" docs/GUIDE.md $'[r]:\n  <gone page.md>' 'link gone page.md'
broken "an HTML link split over two lines" docs/GUIDE.md $'<a\nhref="GONE.md">x</a>' 'link GONE.md'
broken "an HTML link split over two lines, in HTML" docs/GUIDE.html $'<a\nhref="GONE.md">x</a>' 'link GONE.md'

echo "=== links next to code ==="
broken "after a one-line \`\`\`code\`\`\`" docs/GUIDE.md $'```foo```\n[x](GONE.md)' 'link GONE.md'
broken "after a fence with a shorter one inside" docs/GUIDE.md $'````markdown\n```ruby\n```\n````\n[x](GONE.md)' 'link GONE.md'
broken "after a fence that an opening line does not close" docs/GUIDE.md $'```\n```ruby\n```\n[x](GONE.md)' 'link GONE.md'
broken "after a fence in a list item" docs/GUIDE.md $'10. item\n\n    ```sh\n    x\n    ```\n\n[x](GONE.md)' 'link GONE.md'
broken "after a list item whose fence is not closed" docs/GUIDE.md $'- ```\n  x\n\n[x](GONE.md)' 'link GONE.md'

echo "=== valid links ==="
valid "balanced parentheses in a target" docs/GUIDE.md '[x](page_(one).md)'
valid "a target with spaces that exists" docs/GUIDE.md '[x](<a page.md>) and [x](a%20page.md)'
valid "a bold bare URL" docs/GUIDE.md "**$GUIDE_URL/README.md** and ($GUIDE_URL/README.md)."
valid "the anchors of underlined headings" docs/GUIDE.md $'First title\n===========\n\nSecond\ntitle\n---\n\n[x](#first-title) [y](#second-title)'
valid "a link in an HTML comment" docs/GUIDE.md $'<!-- [x](GONE.md) -->\n\n<!--\n```\n<a href="GONE.md">x</a>\n-->'
valid "a link in a fence inside a fence" docs/GUIDE.md $'````markdown\n```\n[x](GONE.md)\n```\n````'
valid "a code span over two lines" docs/GUIDE.md $'`some\n[x](GONE.md)`'

echo "=== broken links to the Workspace guide ==="
broken "a missing guide page" docs/GUIDE.md "[x]($GUIDE_URL/start/gone.md)" "link $GUIDE_URL/start/gone.md"
broken "a missing anchor in a guide page" docs/GUIDE.md "[x]($GUIDE_URL/start/README.md#gone)" "link $GUIDE_URL/start/README.md#gone"
broken "a missing guide page linked from HTML" docs/GUIDE.html "<a href=\"$GUIDE_URL/gone.md\">x</a>" "link $GUIDE_URL/gone.md"
broken "a bare URL to a missing guide page" docs/GUIDE.md "$GUIDE_URL/gone.md" "link $GUIDE_URL/gone.md"
broken "a guide link with another letter case in the host" docs/GUIDE.md "[x](${GUIDE_URL/github.com\/gabrieletassoni/GitHub.com\/GabrieleTassoni}/gone.md)" "/gone.md does not exist"
broken "a guide path that leaves the guide" docs/GUIDE.md "[x]($GUIDE_URL/../README.md)" "leaves workspace-guide/"
broken "a guide link to another branch" docs/GUIDE.md "[x](${GUIDE_URL/release\/3/feature\/x}/README.md)" "not on release/3"

echo "=== the guide's ref ==="
site=$WORK/next-site
cp -r "$FIXTURES/site" "$site"
echo "[x]($GUIDE_URL/new.md)" >> "$site/docs/GUIDE.md"
run 1 "$GUIDE_URL/new.md" "release/3 is the default ref" "$site"
run 0 "Workspace guide at next" "--guide-ref reads the guide at another ref" "$site" --guide-ref next
run 1 "has no workspace-guide/" "a ref without the guide says so" "$FIXTURES/site" --guide-ref before
run 2 "can't fetch" "a ref that doesn't exist stops the check" "$FIXTURES/site" --guide-ref gone

echo "docs-links: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
