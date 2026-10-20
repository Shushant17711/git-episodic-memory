# Contributing

Thanks for taking a look. This project is small on purpose: a Bash engine, a thin
agent adapter, and a skill. The fastest way to help is a reproducible bug report
or a focused PR with a test.

## Before you open an issue

- Run `chatlog doctor` and include the output (redact paths/secrets).
- Run `./tests/test_chatlog.sh` and include the summary.
- Say which agent and version you used, if the problem is adapter-specific.
- Include the exact command and the observed output.

## Development

```bash
git clone https://github.com/Shushant17711/git-episodic-memory.git
cd git-episodic-memory

./tests/test_chatlog.sh
node tests/plugin-smoke.mjs
```

No build step. The plugin is TypeScript-flavored ESM with no type annotations so
it can also be syntax-checked as `.mjs`.

## Design invariants

Read [`AGENTS.md`](AGENTS.md). The short version:

- one commit per turn, one parent, no merges
- pure turn diffs; manual edits go in `sync:` commits
- never mutate the working tree during capture
- bounded queries, function-first
- zero LLM in capture and query
- secrets never reach the snapshot

A PR that changes capture, query semantics, or the plugin hooks should add or
update a test in `tests/`.

## Tests

`tests/test_chatlog.sh` creates throwaway repositories. It needs `git`, `jq`, and
`flock`. It does not touch your real repositories.

`tests/plugin-smoke.mjs` creates a temp repository, imports the OpenCode adapter,
simulates a prompt hook, an idle event, and a read result, and asserts that:

- the turn is captured
- memory is injected into the read result
- the block is labeled untrusted
- the file on disk is unchanged

## Pull requests

- Keep the subject imperative: `fix: clamp line ranges in why`.
- Explain which invariant the change preserves or changes.
- Include the test command you ran and its result.
- Do not reformat unrelated code.
- Do not add a dependency or a network call without prior discussion.

## Reporting security issues

Open a private security advisory rather than a public issue with a working
exploit. See [`docs/security.md`](docs/security.md).
