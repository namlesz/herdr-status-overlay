# Project Agent Rules

## Verification vs. Herdr Coordination

- **Testing & runtime verification:** Use fake Herdr, fake `launchctl`, and local fixtures only. Do not start, stop, restart, modify, or interact with a live Herdr, a running overlay, a real LaunchAgent, or remote machines as a test or verification target.
- **Allowed coordination:** Using Herdr to coordinate, start, or hand off coding agents is permitted when explicitly requested by the user.

## Reporting Standard

Classify every verification claim using three explicit levels:

- `STATIC` — code review, compilation, type checking, or static analysis.
- `TESTED` — automated tests or controlled fixtures/mocks.
- `VERIFIED` — expected end-to-end outcome directly observed in the real environment.

Always list what was **not** verified E2E. A running process or valid JSON alone does not prove an end-to-end scenario; never report `VERIFIED` without observing the actual scenario in the target environment.

## Git Commits and Push

- Always commit your own completed work in logical, focused commits without asking first (follow the repository's Conventional Commits style).
- Never modify, stage, or commit someone else's uncommitted changes; stage only your own files explicitly.
- Run `git push` **only** after explicit user confirmation.
- During deployment `apply` (before or after), suggest running `git push` if there are unpushed commits, and do not repeat the suggestion unnecessarily.

## Blocked Handoff

If you hit a blocker (for example, an upstream `503`, missing permissions, or missing required user input), stop and output a structured handoff with these exact sections:

- `BLOCKED`: concise reason for the blockage.
- `Completed`: what is already done (with `STATIC`/`TESTED`/`VERIFIED` status).
- `Required input`: what is needed from the user or environment to proceed.
- `Next`: the concrete next step once unblocked.

Do not switch agents or delegate to another agent on your own initiative.
