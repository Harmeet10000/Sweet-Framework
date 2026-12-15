# Compare Codex sub-agents

Start a fresh Codex chat in this project. Ask for a role by its exact name, or give both versions the same task in one request.

> Spawn `aha-v1` and `aha-v2` independently with the same question. “I can clap a steady beat but can't read music. Teach me how to feel syncopation using only my hands and feet.” Return both answers verbatim, labeled by agent.

| Role | Original | Revised |
| --- | --- | --- |
| Aha | [`aha-v1`](../../.codex/agents/aha-v1.toml) | [`aha-v2`](../../.codex/agents/aha-v2.toml) |
| Mumbo | [`mumbo-v1`](../../.codex/agents/mumbo-v1.toml) | [`mumbo-v2`](../../.codex/agents/mumbo-v2.toml) |
| Grumpy | [`grumpy-v1`](../../.codex/agents/grumpy-v1.toml) | [`grumpy-v2`](../../.codex/agents/grumpy-v2.toml) |
| Drunken Self | [`drunken-self-v1`](../../.codex/agents/drunken-self-v1.toml) | [`drunken-self-v2`](../../.codex/agents/drunken-self-v2.toml) |

The project roles live in `.codex/agents/`. Each TOML file contains a fixed snapshot of the role instructions. Editing the Markdown sources later leaves these comparisons reproducible. The first three originals came from pre-rewrite backups. Drunken Self's original was reconstructed by reversing the two changes made after the rhythm exercise.

## Other requests to try

- **Mumbo** — “I want my song to feel bigger when the chorus hits, but turning it up sounds cheap. Help me put that into words for the band.”
- **Grumpy** — “We only have 30 minutes to rehearse. Our guitarist wants to play the entire set twice. We keep missing the transitions. What would you do?”
- **Drunken Self** — “Write one short line for three people to perform as a round. Stagger their entrances so a hidden sentence emerges. Give me the score and show how to check it.”

Pick a success criterion before reading either answer. Try a second round on a task from your usual work. If a run changes files or saved preferences, start the other run from the same clean state.
