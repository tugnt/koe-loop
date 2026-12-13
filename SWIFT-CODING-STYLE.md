# Swift Coding Style

Koe Loop uses Swift 6, SwiftUI, Observation, and the official `swift-format` toolchain shipped with Xcode.

## Formatting

- Use four spaces for indentation and aim for a 120-character line length.
- Run `xcrun swift-format format --in-place --configuration .swift-format <files>` to format Swift code.
- Run `rg --files -0 -g '*.swift' | xargs -0 xcrun swift-format lint --strict --configuration .swift-format` before review.
- Keep generated files out of formatting changes. Do not suppress a rule for a single line without explaining why.
- Prefer readable line breaks over compressing expressions to fit the configured width.

## Source conventions

- Follow Swift API Design Guidelines: name operations by their effect, use clear argument labels, and avoid unexplained abbreviations.
- Use the narrowest access level that supports the app or test target. Keep implementation details `private` unless another type has a concrete reason to access them.
- Prefer immutable values and enums that make invalid states difficult to represent. Use protocols at real substitution boundaries, such as audio, persistence, and lesson loading.
- Keep SwiftUI state with the view or model that owns its lifecycle. Do not duplicate derivable state or move presentation-only components into separate view models.
- Keep Core Data managed objects and contexts inside their owning context queue. Pass immutable value models across concurrency boundaries.
- Give each asynchronous operation an owner, cancellation path, and stale-result policy. Do not use unstructured tasks to move blocking synchronous work off the main actor.
- Propagate errors when the caller needs to recover. Use `try?` for best-effort cleanup only; do not turn persistence or user-visible audio failures into success.
- Use `Logger` from OSLog for diagnostics. Do not log transcripts, recordings, credentials, or other private content.
- Comment on invariants, framework constraints, and non-obvious trade-offs; avoid comments that restate the code.

## Tests

- Name tests for observable behavior, not private implementation details.
- Use isolated stores, injected sessions, and controlled continuations for deterministic tests. Do not rely on arbitrary sleeps or live services.
- Assert both the expected result and relevant recovery behavior for failure paths.
