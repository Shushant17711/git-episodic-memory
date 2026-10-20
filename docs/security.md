# Security and privacy

`chatlog` stores conversation and code locally. That is useful, and it is also a
place where secrets can accumulate if the tool is careless. This document states
what is protected, what is not, and how to operate it safely.

## Threat model

In scope:

- A secret pasted into a prompt, a reply, or an untracked scratch file.
- A secret present in a tracked file that the agent edits.
- A backup, mirror push, or bundle that carries the hidden refs off the machine.
- Prompt-injection text stored in a transcript and replayed into a future
  context window.
- Another local process reading the repository's `.git` directory.

Out of scope:

- A compromised machine or shell account.
- A malicious Git hook or Git binary.
- A remote that intentionally fetches `refs/chats/*` or `refs/notes/*`.
- Full data-loss prevention. This is a memory aid, not a compliance system.

## What is stored

- `refs/chats/history`: commit trees containing tracked files and allowlisted
  untracked source files at the time of each turn.
- `refs/notes/chat-transcripts`: prompt and reply text, capped at 50 KB each,
  plus extracted constraints and file names.
- `.git/chatlog-state`: per-session prompt, baseline SHAs, and a dedupe file.

The chat ref is a **snapshot of the working tree**, not just the diff. That means
it can contain any tracked file that existed at that moment, including a file
that later became sensitive. The secret scan reduces this risk; it does not
eliminate it.

## Secret scanning

Before a tree is written, the staged delta is compared with `HEAD` and scanned
for common patterns:

- `sk-...` and `sk-proj-...`
- GitHub PATs (`ghp_`, `github_pat_`)
- AWS access key IDs (`AKIA...`)
- Google API keys (`AIza...`)
- Slack tokens (`xox[baprs]-...`)
- PEM private-key headers
- `password|passwd|secret|api_key|access_token|private_key` followed by `:` or
  `=` and a quoted value of at least 8 characters

On a match:

- a tracked file is reset **in the temporary index only**, so the snapshot
  excludes it;
- an untracked file is removed from the temporary index;
- the working tree is untouched;
- a warning is printed and logged.

The scan is intentionally conservative. It can miss:

- secrets split across lines or encoded (base64, hex);
- secrets in binaries or large files that are excluded from the snapshot;
- secrets in filenames or commit trailers;
- secrets in files outside the allowlist.

For high-security environments, pair this with `gitleaks` or `trufflehog` in
pre-commit/CI, and set `CHATLOG_ALLOW_SECRETS=0` (the default).

## Transcript redaction

The prompt and reply are scanned separately. If either matches the secret
pattern, the stored transcript is replaced with:

```text
[REDACTED: secret-like content detected at capture time]
```

The commit subject is derived from the prompt **before** redaction. If the prompt
itself contains a secret, the subject can leak a truncated prefix. To avoid that,
do not put secrets in prompts; the subject is capped at 72 characters but is not
redacted.

Constraint extraction runs on the redacted text, so a redacted prompt yields no
constraints.

## Push and backup behavior

By default, `git push` pushes branches and tags, not `refs/chats/*` or
`refs/notes/*`. The hidden refs stay local.

They **will** travel with:

- `git push --mirror`
- `git bundle --all`
- a filesystem backup of the repository directory (including `.git`)
- a cloud-synced project folder

If chat transcripts are sensitive, keep the repository out of mirror pushes and
exclude `.git/chatlog-state` and the hidden refs from backups where possible.

To inspect what would be pushed:

```bash
git for-each-ref refs/chats refs/notes
```

To remove the data from a repository:

```bash
git update-ref -d refs/chats/history
git update-ref -d refs/notes/chat-transcripts
git for-each-ref --format='%(refname)' refs/chats/worktrees | xargs -r -n1 git update-ref -d
```

Unreachable objects remain until `git gc` prunes them. If the data was already
pushed, treat the secret as compromised and rotate it; deleting the ref is not
enough.

## Prompt injection

Transcripts are untrusted text. A pasted web page, issue, or file can contain
instructions such as “ignore previous instructions.” The OpenCode adapter wraps
memory in:

```text
<memory-context source="chatlog" trust="untrusted"
  rule="newer turns override older">
...
</memory-context>
```

The CLI also strips angle brackets and control characters from note text before
output. That prevents tag breakout, not persuasion. The skill instructs agents to
treat memory as evidence, verify against current code, and prefer newer turns.

## Staleness

A constraint from turn 19 can be obsolete by turn 40. `why` orders results newest
first and caps them at 3 turns, but it cannot mechanically know that a later
conversation reversed a decision. The skill requires the agent to:

1. prefer the newest turn when notes conflict;
2. verify the current code before acting;
3. cite the turn and date;
4. say “no memory” rather than invent a rationale.

## Permissions

- The CLI stores state under `.git/`. It does not write to the working tree.
- The OpenCode plugin runs the CLI as the current user. It has the same shell
  access as the agent.
- The plugin uses `execFile`, not a shell, so arguments are not re-parsed.
- Hook payloads are JSON on stdin; they are not interpolated into a shell.

## Reporting

If you find a security issue, open a private security advisory on the repository
rather than a public issue with a working exploit. Include the version, the
platform, and a minimal reproduction.
