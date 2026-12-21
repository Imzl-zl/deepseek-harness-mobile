# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase.

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root, or
- **`docs/adr/`**: read the numbered decision records that touch the area you're about to work in. Start from the topic and search the full text rather than assuming the latest number is relevant.

If a glossary doesn't exist, **proceed silently**. Don't flag its absence or suggest creating it upfront. The `/domain-modeling` skill (reached via `/grill-with-docs` and `/improve-codebase-architecture`) creates glossaries lazily when terms actually get resolved. Project decisions use the single `docs/adr/` library and the repository's `decision-notes` workflow. Legacy `.agents/notes/implemented/`, `proposed/`, and `rejected/` trees are read-only migration redirects; `.agents/notes/archived/` is frozen history. Do not treat either as a new write path.

## File structure

Single-context repo (most repos):

```
/
├── GLOSSARY.md
├── docs/adr/
│   ├── 0001-example-decision.md
│   └── ...
└── ...
```

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Flag decision conflicts

If your output contradicts an existing decision record, surface it explicitly rather than silently overriding:

> _Contradicts `docs/adr/0001-adopt-numbered-adr-library.md`, but worth reopening because…_
