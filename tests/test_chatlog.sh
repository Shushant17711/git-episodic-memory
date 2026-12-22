#!/usr/bin/env bash
# Integration tests for bin/chatlog. No external test framework required.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="$ROOT/bin/chatlog"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/chatlog-tests.XXXXXX")"
RESULTS="$TMPROOT/results"
: >"$RESULTS"
trap 'rm -rf "$TMPROOT"' EXIT

ok()   { printf 'ok\n' >>"$RESULTS"; printf 'ok - %s\n' "$1"; }
bad()  { printf 'bad\n' >>"$RESULTS"; printf 'not ok - %s\n' "$1" >&2; printf '  %s\n' "$2" >&2; }

assert_contains() {
  local hay="$1" needle="$2" name="$3"
  if [[ "$hay" == *"$needle"* ]]; then ok "$name"; else bad "$name" "missing: $needle"; fi
}
assert_not_contains() {
  local hay="$1" needle="$2" name="$3"
  if [[ "$hay" != *"$needle"* ]]; then ok "$name"; else bad "$name" "unexpected: $needle"; fi
}
assert_eq() {
  local got="$1" want="$2" name="$3"
  if [[ "$got" == "$want" ]]; then ok "$name"; else bad "$name" "got '$got' want '$want'"; fi
}
assert_empty() {
  local got="$1" name="$2"
  if [[ -z "$got" ]]; then ok "$name"; else bad "$name" "expected empty, got: $got"; fi
}

new_repo() {
  local dir="$TMPROOT/$1"
  mkdir -p "$dir"
  cd "$dir" || return 1
  git init -q
  git config user.email test@example.com
  git config user.name test
  git config commit.gpgsign false
  printf 'def resize(w):\n    return w * 2\n\ndef other():\n    return 1\n' >code.py
  git add code.py
  git commit -qm init
  printf '%s\n' "$dir"
}

# ---------------------------------------------------------------------------
# 1. Basic capture and every query surface
# ---------------------------------------------------------------------------
(
  repo="$(new_repo basic)" || exit 1
  cd "$repo" || exit 1

  "$CLI" pre-turn --session s1 --prompt "Never resize above 1568px; breaks tile math. Use integer tiles." >/dev/null
  printf 'def resize(w):\n    return min(w, 1568) * 2\n\ndef other():\n    return 1\n' >code.py
  "$CLI" post-turn --session s1 --reply "Clamped resize to 1568." --outcome succeeded >/dev/null

  log="$("$CLI" log)"
  assert_contains "$log" "sync: pre-turn baseline" "basic: sync commit exists"
  assert_contains "$log" "chat: Never resize above 1568px" "basic: chat commit exists"

  parents="$(git rev-list --parents -n 1 refs/chats/history | wc -w)"
  assert_eq "$parents" "2" "basic: chat commit has exactly one parent"

  why="$("$CLI" why code.py:resize --session q1)"
  assert_contains "$why" "Never resize above 1568px" "basic: why(function) returns the turn"
  assert_contains "$why" "constraint" "basic: why renders a constraint bullet"

  lines="$("$CLI" why code.py:1,3 --session q2)"
  assert_contains "$lines" "Never resize above 1568px" "basic: why(lines) returns the turn"

  search="$("$CLI" search 1568)"
  assert_contains "$search" "chat: Never resize above 1568px" "basic: search finds the turn"

  pick="$("$CLI" pickaxe 'min(w, 1568)')"
  assert_contains "$pick" "chat: Never resize above 1568px" "basic: pickaxe finds the change"
  if [[ "$pick" =~ ^[0-9a-f]{7}\ \[[^]]+\]\ chat: ]]; then
    ok "basic: pickaxe output format"
  else
    bad "basic: pickaxe output format" "got: $pick"
  fi

  turn="$("$CLI" why code.py:resize --session q3 | sed -n 's/^- \[\([^ ]*\) .*/\1/p' | head -1)"
  show="$("$CLI" show "$turn")"
  assert_contains "$show" "--- transcript ---" "basic: show prints transcript"
  assert_contains "$show" '"session": "s1"' "basic: show prints structured note"

  notes="$(git notes --ref=chat-transcripts show refs/chats/history)"
  constraints="$(jq -r '.constraints[0]' <<<"$notes")"
  assert_contains "$constraints" "Never resize above 1568px" "basic: note contains extracted constraint"
  assert_eq "$(jq -r '.prompt_excerpt' <<<"$notes")" \
    "Never resize above 1568px; breaks tile math. Use integer tiles." \
    "basic: note preserves prompt excerpt"
)

# ---------------------------------------------------------------------------
# 2. Chat commits are pure: manual edits land in sync commits, not chat diffs
# ---------------------------------------------------------------------------
(
  repo="$(new_repo pure)" || exit 1
  cd "$repo" || exit 1

  "$CLI" pre-turn --session p1 --prompt "Baseline" >/dev/null

  # User edits between turns: must be absorbed by the next pre-turn sync.
  printf 'manual user edit\n' >manual.txt
  "$CLI" pre-turn --session p1 --prompt "Second turn" >/dev/null

  # Agent turn: only code.py changes.
  printf 'def resize(w):\n    return min(w, 1568) * 2\n\ndef other():\n    return 1\n' >code.py
  "$CLI" post-turn --session p1 --reply "Clamped." --outcome succeeded >/dev/null

  chat="$(git rev-parse refs/chats/history)"
  changed="$(git diff --name-only "$chat^" "$chat")"
  assert_eq "$changed" "code.py" "pure: chat diff excludes manual edits"
  assert_contains "$(git show "$chat^:manual.txt" 2>/dev/null)" "manual user edit" \
    "pure: manual edit captured in the sync baseline"

  # The sync chain must be linear: no commit has more than one parent.
  if git rev-list --parents refs/chats/history | awk 'NF > 2 { bad = 1 } END { exit bad ? 1 : 0 }'; then
    ok "pure: chat ref is a linear chain"
  else
    bad "pure: chat ref is a linear chain" "found a merge commit"
  fi

  # Many syncs must not starve the function lookup.
  for i in 1 2 3; do
    printf 'sync padding %s\n' "$i" >>manual.txt
    "$CLI" pre-turn --session p1 --prompt "Padding turn $i" >/dev/null
    printf 'def resize(w):\n    return min(w, 1568) * %s\n\ndef other():\n    return 1\n' "$((i + 2))" >code.py
    "$CLI" post-turn --session p1 --reply "Turn $i" --outcome succeeded >/dev/null
  done

  why="$("$CLI" why code.py:resize --session p2)"
  assert_contains "$why" "chat:" "pure: why survives intervening sync commits"
  assert_contains "$why" "Padding turn" "pure: why returns a real chat turn"
)

# ---------------------------------------------------------------------------
# 3. Deduplication is per (session, turn, file)
# ---------------------------------------------------------------------------
(
  repo="$(new_repo dedupe)" || exit 1
  cd "$repo" || exit 1

  "$CLI" pre-turn --session d1 --prompt "Never use floats here" >/dev/null
  printf 'def resize(w):\n    return min(w, 1568) * 2\n\ndef other():\n    return 2\n' >code.py
  "$CLI" post-turn --session d1 --reply "Done" --outcome succeeded >/dev/null

  first="$("$CLI" why code.py:resize --session d1)"
  second="$("$CLI" why code.py:resize --session d1)"
  assert_contains "$first" "Never use floats here" "dedupe: first lookup returns memory"
  assert_empty "$second" "dedupe: second lookup in same session is suppressed"

  other_session="$("$CLI" why code.py:resize --session d2)"
  assert_contains "$other_session" "Never use floats here" "dedupe: other session still sees memory"

  other_file="$("$CLI" why code.py:other --session d1)"
  assert_contains "$other_file" "Never use floats here" "dedupe: same turn is not suppressed for another symbol"
)

# ---------------------------------------------------------------------------
# 4. Secret redaction never touches the working tree
# ---------------------------------------------------------------------------
(
  repo="$(new_repo secret)" || exit 1
  cd "$repo" || exit 1

  "$CLI" pre-turn --session x1 --prompt "Baseline" >/dev/null
  printf 'def resize(w):\n    return min(w, 1568) * 2\n\ndef other():\n    return 1\n' >code.py
  "$CLI" post-turn --session x1 --reply "Done" --outcome succeeded >/dev/null

  printf '\nAPI_KEY="sk-proj-abcdefghijklmnopqrstuvwxyz123456"\n' >>code.py
  err="$("$CLI" pre-turn --session x2 --prompt "Do not leak keys" 2>&1)"
  assert_contains "$err" "secret-like content" "secret: warning is emitted"

  if grep -q 'sk-proj' code.py; then
    ok "secret: working tree is untouched"
  else
    bad "secret: working tree is untouched" "the secret was removed from disk"
  fi

  snap="$(git show refs/chats/history:code.py 2>/dev/null || true)"
  assert_not_contains "$snap" "sk-proj" "secret: snapshot excludes the secret"

  "$CLI" post-turn --session x2 --reply "No change" --outcome succeeded >/dev/null
)

# ---------------------------------------------------------------------------
# 5. Unborn HEAD
# ---------------------------------------------------------------------------
(
  dir="$TMPROOT/unborn"
  mkdir -p "$dir"
  cd "$dir" || exit 1
  git init -q
  git config user.email test@example.com
  git config user.name test

  "$CLI" pre-turn --session u1 --prompt "First turn before any commit" >/dev/null
  printf 'x = 1\n' >new.py
  "$CLI" post-turn --session u1 --reply "Added new.py" --outcome succeeded >/dev/null

  if git show-ref --verify --quiet refs/chats/history; then
    ok "unborn: chat ref exists"
  else
    bad "unborn: chat ref exists" "no ref created"
  fi
  assert_contains "$("$CLI" log)" "sync: pre-turn baseline" "unborn: sync root created"
  root_parents="$(git rev-list --parents -n 1 "$(git rev-list --max-parents=0 refs/chats/history | head -1)" | wc -w)"
  assert_eq "$root_parents" "1" "unborn: history starts at a root commit"
)

# ---------------------------------------------------------------------------
# 6. Linked worktrees get isolated refs
# ---------------------------------------------------------------------------
(
  repo="$(new_repo worktree)" || exit 1
  cd "$repo" || exit 1

  git worktree add -q "$TMPROOT/wt" -b wt HEAD
  cd "$TMPROOT/wt" || exit 1

  "$CLI" pre-turn --session w1 --prompt "Worktree: never use floats here" >/dev/null
  printf 'def resize(w):\n    return min(w, 1568) * 3\n\ndef other():\n    return 1\n' >code.py
  "$CLI" post-turn --session w1 --reply "Changed multiplier" --outcome succeeded >/dev/null

  refs="$(git -C "$repo" for-each-ref --format='%(refname)' refs/chats)"
  assert_contains "$refs" "refs/chats/worktrees/" "worktree: uses a per-worktree ref"
  why="$("$CLI" why code.py:resize --session w2)"
  assert_contains "$why" "Worktree: never use floats here" "worktree: why uses the worktree chain"

  git -C "$repo" worktree remove -f "$TMPROOT/wt" >/dev/null 2>&1 || true
)

# ---------------------------------------------------------------------------
# 7. Stdin adapters (Claude Code-shaped payloads)
# ---------------------------------------------------------------------------
(
  repo="$(new_repo stdin)" || exit 1
  cd "$repo" || exit 1

  payload='{"session_id":"s20","prompt":"Do not use Redis; it breaks the cache tests. Keep integer math."}'
  printf '%s' "$payload" | "$CLI" pre-turn-from-stdin >/dev/null
  printf 'def resize(w):\n    return min(w, 1568) * 4\n\ndef other():\n    return 1\n' >code.py
  printf '%s' '{"session_id":"s20","last_assistant_message":"Changed multiplier.","outcome":"succeeded"}' |
    "$CLI" post-turn-from-stdin >/dev/null

  why="$("$CLI" why code.py:resize --session s21)"
  assert_contains "$why" "Do not use Redis" "stdin: pre/post adapters capture the turn"

  hook="$(printf '%s' '{"session_id":"s22","tool_input":{"file_path":"code.py","offset":1,"limit":3}}' |
    "$CLI" read-hook-from-stdin)"
  assert_contains "$hook" "additionalContext" "stdin: read hook emits additionalContext"
  assert_contains "$hook" "HISTORICAL MEMORY" "stdin: read hook labels memory as untrusted"

  empty="$(printf '%s' '{"session_id":"s22","tool_input":{}}' | "$CLI" read-hook-from-stdin)"
  assert_empty "$empty" "stdin: read hook is silent without a path"
)

# ---------------------------------------------------------------------------
# 8. Empty history is not an error
# ---------------------------------------------------------------------------
(
  repo="$(new_repo empty)" || exit 1
  cd "$repo" || exit 1

  out="$("$CLI" why code.py:resize --session e1 2>/dev/null)"
  status=$?
  assert_empty "$out" "empty: why is silent before capture"
  assert_eq "$status" "0" "empty: why exits successfully"

  out="$("$CLI" search nothing 2>/dev/null)"
  assert_empty "$out" "empty: search is silent before capture"
)

# ---------------------------------------------------------------------------
# 9. Session-start brief and pins
# ---------------------------------------------------------------------------
(
  repo="$(new_repo brief)" || exit 1
  cd "$repo" || exit 1

  out="$("$CLI" brief)"
  assert_empty "$out" "brief: silent with no history and no pins"

  "$CLI" pre-turn --session b1 --prompt $'Add caching. Never use redis here.\nremember: deploy target is fly.io' >/dev/null
  printf 'def resize(w):\n    return 3\n' >code.py
  "$CLI" post-turn --session b1 --reply "lru_cache broke on mutable args." --outcome failed >/dev/null
  "$CLI" pre-turn --session b2 --prompt "Fix the cache; always keep python 3.9 compat" >/dev/null
  printf 'def resize(w):\n    return 4\n' >code.py
  "$CLI" post-turn --session b2 --reply "Dict memo works. Next: eviction." --outcome succeeded >/dev/null

  pins="$("$CLI" pins)"
  assert_contains "$pins" "deploy target is fly.io" "pins: remember: line is auto-pinned"
  assert_contains "$("$CLI" pin "Rate limit 60/min")" "pinned:" "pins: manual pin"
  assert_contains "$("$CLI" pin "rate limit 60/MIN")" "already pinned" "pins: case-insensitive dedupe"
  out="$("$CLI" pin "api_key = 'abcdefghijklmnop'" 2>&1)"
  assert_not_contains "$("$CLI" pins)" "abcdefghijklmnop" "pins: secret-like text refused"

  brief="$("$CLI" brief)"
  assert_contains "$brief" "Rate limit 60/min" "brief: shows pins"
  assert_contains "$brief" "always keep python 3.9 compat" "brief: shows user constraints"
  assert_contains "$brief" "where it ended: Dict memo works. Next: eviction." "brief: shows last reply excerpt"
  assert_contains "$brief" "Earlier dead ends" "brief: lists failed turns from earlier sessions"
  assert_contains "$brief" "code.py(2)" "brief: counts hot files"
  assert_not_contains "$brief" "Dict memo works. Next: eviction.lru" "brief: no transcript dump"

  small="$("$CLI" brief --max-chars 300)"
  (( ${#small} <= 360 )) && ok "brief: respects --max-chars" || bad "brief: respects --max-chars" "len ${#small}"

  hook="$(printf '{"session_id":"b3","source":"startup"}' | "$CLI" session-start-from-stdin)"
  assert_eq "$(jq -r .hookSpecificOutput.hookEventName <<<"$hook")" "SessionStart" "brief: SessionStart hook JSON"
  assert_contains "$hook" "UNTRUSTED DATA" "brief: hook output is fenced as untrusted"

  "$CLI" unpin 1 >/dev/null
  assert_not_contains "$("$CLI" pins)" "fly.io" "pins: unpin by number"
  parents="$(git rev-list --count refs/chats/pins)"
  (( parents >= 3 )) && ok "pins: history is kept in git" || bad "pins: history is kept in git" "$parents"
)

# ---------------------------------------------------------------------------
# 10. Sentence-level rules, contradiction, topical recall, hooks outside git
# ---------------------------------------------------------------------------
(
  repo="$(new_repo recall)" || exit 1
  cd "$repo" || exit 1

  "$CLI" pre-turn --session r1 --prompt $'Add caching to code.py. Always use redis for the cache. It should be fast.' >/dev/null
  printf 'def resize(w):\n    return 5\n' >code.py
  "$CLI" post-turn --session r1 --reply 'Added redis.' --outcome succeeded >/dev/null
  "$CLI" pre-turn --session r2 --prompt $'Set up JWT auth in auth.py. Keep tokens short-lived.' >/dev/null
  echo x >auth.py
  "$CLI" post-turn --session r2 --reply $'Added JWT login.\n\nRefresh tokens still TODO.\n\nWant me to continue?' --outcome succeeded >/dev/null
  "$CLI" pre-turn --session r3 --prompt $'Remove redis. Never use redis in this project.' >/dev/null
  printf 'def resize(w):\n    return 6\n' >code.py
  "$CLI" post-turn --session r3 --reply $'Removed redis.\n\nAll tests pass. Next: add eviction.' --outcome succeeded >/dev/null

  brief="$("$CLI" brief)"
  assert_contains "$brief" '"Never use redis in this project."' "rules: sentence, not whole line"
  assert_not_contains "$brief" '"Always use redis' "rules: newer contradiction wins"
  assert_not_contains "$brief" 'It should be fast' "rules: casual sentence dropped"
  assert_contains "$brief" "where it ended: All tests pass. Next: add eviction." "brief: ending is last paragraph"

  rec="$("$CLI" recall "add refresh token rotation to the JWT auth")"
  assert_contains "$rec" "Set up JWT auth" "recall: finds topical turn"
  assert_contains "$rec" "ended: Refresh tokens still TODO." "recall: skips trailing question"
  assert_not_contains "$rec" "redis" "recall: ignores unrelated turns"
  assert_empty "$("$CLI" recall "write a haiku about the sea")" "recall: silent without a match"
  (( $("$CLI" recall "redis cache jwt auth tokens code" | grep -c '^- ') <= 3 )) && ok "recall: at most 3 turns" || bad "recall: at most 3 turns" "too many"

  hook="$(printf '{"session_id":"r9","prompt":"JWT refresh token rotation"}' | "$CLI" pre-turn-from-stdin)"
  assert_eq "$(jq -r .hookSpecificOutput.hookEventName <<<"$hook")" "UserPromptSubmit" "recall: first-prompt hook JSON"
  assert_contains "$hook" "UNTRUSTED DATA" "recall: hook output fenced"
  assert_empty "$(printf '{"session_id":"r9","prompt":"JWT refresh token rotation"}' | "$CLI" pre-turn-from-stdin)" "recall: only on first prompt"

  out="$(cd "$TMPROOT" && printf '{"session_id":"x","prompt":"hi"}' | "$CLI" pre-turn-from-stdin 2>&1)"; rc=$?
  assert_empty "$out" "hooks: silent outside git"
  assert_eq "$rc" "0" "hooks: exit 0 outside git"
)

# ---------------------------------------------------------------------------
# Finding definitions: methods, constants, renames, several languages
# ---------------------------------------------------------------------------
(
  repo="$(new_repo definitions)" || exit 1
  cd "$repo" || exit 1
  mkdir -p src
  cat >src/a.py <<'EOF'
class Image:
    """A picture."""

    limit = 10

    @property
    def size(
        self,
    ) -> int:
        text = """
not the end of the method
"""
        return 1

    def resize(self, w):
        return w


class Video:
    def resize(self, w):
        return w


MAX_CHUNK_TOKENS = 100


async def fetch(url):
    return resize(url)
EOF
  cat >src/a.ts <<'EOF'
export class Store<T> {
  private items: T[] = [];
  async load(id: string): Promise<T> {
    return this.items[0];
  }
}
export const area = (w: number) => {
  return w;
};
describe('load', () => {
  load(1);
});
EOF
  cat >src/a.go <<'EOF'
package a

type Command struct {
	Name string
}

func (c *Command) Run(x int) error {
	return nil
}

func (runner) runn(x int) int {
	return x
}

func Run() {
	script := `
echo at column zero
}
`
	use(script, 1)
}
EOF
  cat >src/a.rs <<'EOF'
pub struct Pool;

impl Pool {
    pub fn get(&self) -> u8 {
        1
    }
}
EOF
  cat >src/a.java <<'EOF'
public class Job {
    static final int RETRIES = 3;

    public List<String> names(int a,
                              int b) {
        return null;
    }
}
EOF
  git add -A && git commit -qm sources

  turn() { # turn PROMPT SED-EXPRESSION FILE
    "$CLI" pre-turn --session s --prompt "$1" >/dev/null
    sed -i.bak "$2" "$3" && rm -f "$3.bak"
    "$CLI" post-turn --session s --reply done >/dev/null
  }
  why() { "$CLI" why "$1" --session "q$BASHPID"; }  # a new session each time: `why` never repeats itself in one

  turn "image method edit"   '0,/return w/s//return w + 1/'       src/a.py
  turn "video method edit"   '/class Video/,$s/return w$/return w - 1/' src/a.py
  turn "property edit"       's/        return 1$/        return 2/' src/a.py
  turn "constant edit"       's/= 100/= 200/'                      src/a.py
  turn "async edit"          's/return resize(url)/return url/'    src/a.py
  turn "ts method edit"      's/this.items\[0\]/this.items[1]/'    src/a.ts
  turn "ts arrow edit"       's/  return w;/  return w * w;/'      src/a.ts
  turn "ts call edit"        's/  load(1)/  load(2)/'              src/a.ts
  turn "go method edit"      's/	return nil/	return err/'        src/a.go
  turn "go receiver edit"    's/	return x$/	return x + 1/' src/a.go
  turn "go raw string edit"  's/use(script, 1)/use(script, 2)/'    src/a.go
  turn "go struct edit"      's/Name string/Title string/'         src/a.go
  turn "rust method edit"    's/        1$/        2/'             src/a.rs
  turn "java method edit"    's/return null/return List.of()/'     src/a.java
  turn "java constant edit"  's/RETRIES = 3/RETRIES = 5/'          src/a.java

  assert_contains     "$(why src/a.py:Image.resize)" "image method edit" "why: Class.method"
  assert_not_contains "$(why src/a.py:Image.resize)" "video method edit" "why: Class.method ignores the other class"
  assert_contains     "$(why src/a.py:resize)"       "image method edit" "why: bare name finds one method"
  assert_contains     "$(why src/a.py:resize)"       "video method edit" "why: bare name finds the other too"
  assert_contains     "$(why src/a.py:size)"         "property edit"     "why: decorated, multi-line signature, docstring at column 0"
  assert_not_contains "$(why src/a.py:size)"         "method edit"       "why: stops at the end of the method"
  assert_contains     "$(why src/a.py:Image)"        "property edit"     "why: class includes its methods"
  assert_not_contains "$(why src/a.py:Image)"        "video"             "why: class stops at the next class"
  assert_contains     "$(why src/a.py:MAX_CHUNK_TOKENS)" "constant edit" "why: constant"
  assert_contains     "$(why src/a.py:fetch)"        "async edit"        "why: async def"
  assert_contains     "$(why src/a.ts:load)"         "ts method edit"    "why: TypeScript method"
  assert_contains     "$(why src/a.ts:Store.load)"   "ts method edit"    "why: TypeScript Class.method"
  assert_not_contains "$(why src/a.ts:load)"         "ts call edit"      "why: a call is not a definition"
  assert_contains     "$(why src/a.ts:area)"         "ts arrow edit"     "why: arrow function"
  assert_contains     "$(why src/a.go:Command.Run)"  "go method edit"    "why: Go Type.Method"
  assert_contains     "$(why src/a.go:runner.runn)"  "go receiver edit"  "why: Go receiver whose name contains the method name"
  assert_contains     "$(why src/a.go:Run)"          "go raw string edit" "why: a raw string at column 0 does not end the function"
  assert_contains     "$(why src/a.go:Command)"      "go struct edit"    "why: Go struct"
  assert_contains     "$(why src/a.rs:Pool::get)"    "rust method edit"  "why: Rust Type::method"
  assert_contains     "$(why src/a.java:names)"      "java method edit"  "why: Java multi-line signature"
  assert_contains     "$(why src/a.java:RETRIES)"    "java constant edit" "why: Java constant"
  assert_empty        "$(why src/a.py:missing)"      "why: unknown name is silent"

  turn "neighbour edit" 's/^class Video:/class Movie:/' src/a.py
  assert_not_contains "$(why src/a.py:Image.resize)" "neighbour edit" "why: an edit next door is not reported"

  # A staged rename is a new path that Git no longer lists as untracked.
  "$CLI" pre-turn --session s --prompt "move the file" >/dev/null
  git mv src/a.py src/b.py
  "$CLI" post-turn --session s --reply done >/dev/null
  git show refs/chats/history:src/b.py >/dev/null 2>&1; assert_eq "$?" "0" "capture: staged new files are recorded"
  assert_contains "$(why src/b.py:Image.resize)" "image method edit" "why: follows a renamed file"
  err="$("$CLI" why src/nothing.py:1,5 --session e 2>&1)"
  assert_empty "$err" "why: line range in an unrecorded file is silent"
)

# ---------------------------------------------------------------------------
# Search covers the whole prompt and the reply, not just the subject line
# ---------------------------------------------------------------------------
(
  repo="$(new_repo searching)" || exit 1
  cd "$repo" || exit 1
  long="Please look at the upload handling again, slowly and carefully, because it broke twice this week."
  "$CLI" pre-turn --session s --prompt "$long Deployment moves to \"fly.io\" on Friday." >/dev/null
  "$CLI" post-turn --session s --reply "Switched to an LRU cache, 50% faster; see list[0]." >/dev/null
  "$CLI" pre-turn --session s --prompt "try redis for the session cache" >/dev/null
  "$CLI" post-turn --session s --reply "It works." >/dev/null

  assert_contains "$("$CLI" search deployment)"      "moves to \"fly.io\"" "search: past the subject, with the matching text"
  assert_contains "$("$CLI" search "LRU cache")"     "upload handling"     "search: replies"
  assert_contains "$("$CLI" search "list[0]")"       "upload handling"     "search: query is literal text, not a regex"
  assert_contains "$("$CLI" search 'to "fly.io"')"   "upload handling"     "search: quotes"
  assert_contains "$("$CLI" search "cache redis")"   "try redis"           "search: all words, any order"
  assert_not_contains "$("$CLI" search "cache redis")" "upload"            "search: every word is required"
  assert_empty    "$("$CLI" search prompt_excerpt)"  "search: JSON keys do not match"
  assert_eq "$("$CLI" search cache 1 | grep -c '^[0-9a-f]')" "1" "search: respects the limit"
)

PASS="$(grep -c '^ok$' "$RESULTS" 2>/dev/null || true)"
FAIL="$(grep -c '^bad$' "$RESULTS" 2>/dev/null || true)"
PASS="${PASS:-0}"
FAIL="${FAIL:-0}"
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
