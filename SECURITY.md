# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 0.1.x | Yes |

## Reporting a vulnerability

Open a private security advisory on this repository:

<https://github.com/Shushant17711/git-episodic-memory/security/advisories/new>

Do not open a public issue with a working exploit. Include:

- the version (`chatlog version`)
- platform, Git version, and shell
- a minimal reproduction
- the impact you believe it has

## Scope

The main risks are local data exposure, not remote compromise:

- secrets captured in a snapshot or transcript
- hidden refs carried by `git push --mirror` or backups
- prompt-injection text replayed from an old transcript

See [`docs/security.md`](docs/security.md) for the full threat model and the
built-in mitigations.

## What is not a vulnerability

- The hidden refs being present in `.git` (that is the design).
- `git push --mirror` carrying the refs (documented behavior).
- Memory being stale (newer turns override older ones; the skill says so).
- Keyword search missing a semantically related phrase (documented limitation).
