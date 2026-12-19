# Reviewable semantic migrations

[Architectural review](requirements.md#architectural-review)

A fix plan contains a stable action ID, schema version, intent, exact input digests,
resolved symbols, edits with old and new ranges, preconditions, expected graph delta,
verification selectors and rollback data. Untrusted plans are parsed as data.

1. Resolve the symbol in every target profile. Require an unambiguous syntax node and
   binding. Distinguish declarations, references, comments, strings, shadowed locals,
   re-exports and generated outputs. Edit the authoring source only.
2. Preview by default. Sort files by normalized relative path and edits by range.
   Reject overlap, stale content, generated files, symlink escape, unsupported syntax,
   unknown callers or changes outside the requested scope.
3. Stage in an isolated copy, preserve unrelated edits and formatting, reparse, compile
   and run the conservative impact plan. Require the declared semantic delta and an
   empty second preview. Any failure leaves the original workspace untouched.
4. With explicit apply authority revalidate digests under a workspace edit lock.
   Journal the originals and commit replacements with recovery for interruption between
   files. Roll back only files still matching the staged digests. Never overwrite new
   user edits. On conflict stop and identify each file requiring review.
5. Emit a structured diff, checks run, files affected and rollback status. A security,
   deployment or persistence decision must expose choices and their consequences.

**Executable subset.** The [fixture editor](experiments/ax.py) tokenizes literal
`comptime` assignments in one known Mojo struct, resolves the unique `max_id` field and
replaces only its literal after checking the revision. The runner builds temporary
copies and checks idempotence, interference, ambiguity, overlapping edits and changed
behavior. A general codemod requires compiler-resolved symbols and source-preserving
syntax trees. Never enable arbitrary project edits using this fixture parser.
