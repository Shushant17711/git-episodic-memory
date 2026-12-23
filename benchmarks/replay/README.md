# Replay benchmark

Does `chatlog why file:name` find the turns that really changed a function?

1. Take the last 200 commits of a real project.
2. Replay each one as an agent turn: `pre-turn`, change the files, `post-turn`, then commit.
3. Pick up to 150 functions, methods and classes that changed, and ask `chatlog why` about each.
4. Compare with the truth, found by parsing every version of every file with tree-sitter.

```bash
pip install tree-sitter tree-sitter-python tree-sitter-typescript tree-sitter-go
python replay.py --out mine.jsonl      # all eight projects, about half an hour
python score.py mine.jsonl
```

`commits.json` pins the exact commits. `results.jsonl` holds every published answer, before and after.

## Read the numbers with these in mind

- Commits stand in for agent turns. They are bigger and tidier than most real turns.
- click, requests, httpx, zod and cobra were used to find and fix problems. typer, pinia and gin were run
  only when the code was done. That run showed one more bug, with Go receivers asked for as
  `Type.Method`. It is fixed, and the published held-out numbers are from before that fix.
- When a class or method is renamed, chatlog keeps following it and the truth does not, so some of its
  "wrong" turns are arguably right.
- "Found" means the *latest* turn that changed the definition is in the answer.
