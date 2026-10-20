## Summary

<!-- What changed and why. -->

## Invariants

<!-- Which design invariant does this touch? See AGENTS.md. -->

## Tests

```console
$ ./tests/test_chatlog.sh
$ node tests/plugin-smoke.mjs
```

## Checklist

- [ ] `bash -n` passes on changed scripts
- [ ] The chat ref remains linear (no merge commits)
- [ ] A chat commit's diff is still one turn
- [ ] Capture does not mutate the working tree
- [ ] Queries remain bounded and function-first
- [ ] Capture and query remain zero-LLM
- [ ] Docs updated if behavior changed
