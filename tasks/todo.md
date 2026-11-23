# Repository baseline

- [x] Record the current 2.4.2 app, tests, icon and build script on `main`.
- [x] Split application navigation, browsing, review and overview into feature owners;
  keep shared UI components and display strings distinct from cleanup policy.
- [x] Isolate scanner-domain code, retaining CLI compatibility and offline packaged resources.
- [x] Verify a clean export contains the package inputs and passes both test suites.
- [x] Document module boundaries, accessibility parity and verification results before handoff.

## Review — 2026-11-23

- Local `main` begins at the tagged `v2.4.2` source baseline. The repository is the
  app directory; neighboring audit reports, build products and credentials are not part of it.
- [Architecture and ownership](../ARCHITECTURE.md) identifies feature owners, pure
  browsing rules and the boundary between presenting results and authorizing mutation.
- Clean export: 80 core Swift tests, 12 app Swift tests and 99 Python scanner
  tests passed. The three new parameterized Swift tests cover 14 browsing cases.
- All 13 live view definitions split from the former window file matched the
  baseline after allowing for file-scope visibility. This includes action wiring
  and accessibility modifiers. The unused private progress view was removed.
- The universal ZIP contained both arm64 and x86_64. The extracted scanner
  successfully rechecked a synthetic fixture under isolated Python, created no
  bundle bytecode, and the app still passed strict signature verification.
- No live cleanup, app replacement, interactive UI/VoiceOver test or Intel
  execution was performed for this source reorganization. The package is ad-hoc
  signed, not notarized.
