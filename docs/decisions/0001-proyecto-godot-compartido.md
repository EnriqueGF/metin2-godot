# ADR 0001: shared Godot project with per-role exports

- Status: accepted
- Date: 2026-07-18

## Context

Client and server must share contracts, IDs, pure rules and manifests, but the
server must not load presentation code nor accept decisions from the client.
Keeping independent Godot projects would duplicate types and make it easy for
them to drift apart.

## Decision

Use a single Godot 4.7 project with `client`, `server` and `shared` folders. The
bootstrap selects a role; the production presets build distinct exports.
`shared` does not depend on `client`. The server export is headless and excludes
visual resources.

## Consequences

- An incompatible contract change fails in a single build/test.
- Pure rules can be tested headless.
- Dependency boundaries and export filters have to be enforced.
- Sharing a repository does not mean sharing authority: the server still
  validates every command.

## Rejected alternatives

- Two projects from the start: better isolation, but duplication and drift far
  too early.
- Embedding the old C++ server: keeps the networking, SQL, exploits and coupling
  that the migration wants to retire.
