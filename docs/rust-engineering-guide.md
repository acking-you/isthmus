# Rust engineering guide

Apply these rules to the code you touch. The task, [repository rules](../AGENTS.md)
and workspace lints take precedence. Keep unrelated rewrites, new dependencies
and lint policy changes out of a focused patch.

## Crates and dependencies

- Start a focused crate for a new or growing subsystem. Keep small details
  with their owner. Sharing a type should pull in only the dependencies
  needed to describe it. Move shared contracts down the dependency graph
  and inject implementations from above. Preserve existing import paths
  with re-exports when extracting code.
- Keep executables in leaf packages. `isthmus-cli` owns the command line.
  The app's composition root is `ui/native/isthmus_ffi`. It connects the
  clipboard and link services without either crate depending on the other.
  Follow the [dependency map](architecture.md#project-structure).
- Keep decisions portable. Put each feature's OS calls in
  `src/platform/<os>`, selected at compile time. Use plain Rust values for
  input rules, recovery decisions, peer selection and wire data. Keep
  runtime, I/O and transport dependencies out of pure data crates.
- Declare each dependency once in `[workspace.dependencies]`. Members use
  `.workspace = true` and enable only the features they need. Set
  `default-features = false` at the workspace root when any member needs
  that choice. Reserve optional `dep:` features for optional integrations.
- Use the pinned objc2 family for macOS bindings. Mixing in
  `core-foundation`, `core-graphics` or `io-kit-sys` introduces incompatible
  types. Resolve private symbols with `dlsym`, provide a public fallback,
  and limit effects to the process lifetime.
- Inherit edition 2024, Rust 1.100.0 and `[lints] workspace = true`. Change
  the toolchain file, `rust-version` and workflow pins together.

## Types and zero-cost abstractions

- Model closed choices as enums and match each case explicitly where a
  new variant requires a decision. Destructure fields in manual merges,
  equality and hashing so newly added fields get reviewed.
- Enforce invariants at construction and deserialization. Use `NonZero<T>`
  for a nonzero value or a private-field type with a fallible constructor
  and `#[serde(try_from = "Raw")]`.
- Prefer generic bounds, borrowed inputs, iterators and static dispatch.
  Use `dyn` at open boundaries such as stored callbacks and test doubles.
  For a sendable async trait method, return `impl Future<Output = T> + Send`.
  Box the future only where type erasure is needed.
- Reuse buffers in per-event and per-frame loops. Share immutable snapshots
  with `Arc` and borrow unchanged data with `Cow` where it pays off. Stream
  large payloads instead of building a JSON tree just to inspect or count
  bytes. Key caches on every input that affects the result.
- Follow the [tap budget](architecture.md#input-and-recovery). Measure before
  and after changing the tap path. Include the environment with results and
  publish only measured figures.

## Errors and safety

- Preserve typed causes. Use `snafu` in `isthmus-core` and `isthmus-input`
  with the lower error as `source`. Give callers variants with the path,
  device or operation needed for recovery. Keep `thiserror` and `anyhow` out
  of the workspace.
- Branch on variants and codes. Convert to the FFI's hand-written
  `ErrorCode` and an actionable message at the boundary. Keep private
  payloads out of diagnostics. Prevent unwinding across the C ABI.
- Match retryable failures explicitly. Retry only idempotent work with
  bounded backoff and an overall deadline. Bound each attempt by the time
  remaining. A failed read of existing state must reach the caller.
- Use checked access for untrusted sizes and indices. Return an error on a
  possible failure. Make cleanup synchronous, non-blocking and panic-free.
  Provide an explicit fallible close when the caller must observe failure.
  Under `panic = "abort"`, unwinding and `Drop` cannot provide recovery.
- Document each item in full sentences explaining its purpose. A module's
  `//!` describes the design choice. Every unsafe block needs a local
  `// SAFETY:` explanation and every unsafe function a `# Safety` section.

## Async and concurrency

- At each `.await` or `?`, account for cancellation or early return. Establish
  rollback guards before changing ownership or counters. Hold synchronous
  locks only for the state transition. Release them before awaiting.
- Race only cancellation-safe futures in `select!`. Keep partial reads and
  writes outside a restarted branch. Put cancellation first under
  `biased;`. Use `watch` for state and resync after broadcast lag.
- Own tasks and stop them on shutdown. Use a `JoinSet` or tracked tasks
  with cancellation where appropriate. Dropping a token alone leaves work
  running. Blocking jobs need a cooperative stop condition even after a
  timeout. Avoid `block_in_place` on a current-thread runtime.
- Bound network frames, peer-selected sizes, queues and captured output.
  Define what happens at capacity and isolate slow consumers. Supervised
  children need group-wide cleanup, unused stdin closed and prompts off.

## Files and wire formats

Use `isthmus_core::paths` for locations, `instance` for process locks and
`durable_file` for atomic replacement. Respect the
[settings and protocol rules](architecture.md#data-and-protocols). Default
added fields, round-trip unknown keys through flattened maps and decode
unknown enum values into a safe variant. Reserve strict schemas for inputs
that always travel between components of the same version.

## Tests and lints

Keep tests focused on these six contracts across Rust, Flutter and native code.

1. **Input behavior.** Device classification, shortcut decisions, mouse
   behavior and the low-latency tap's safety boundaries.
2. **User-owned state.** Settings compatibility, atomic persistence,
   exclusive ownership, HID merge and recovery after failure.
3. **Peer interoperability.** Discovery decisions, path selection, wire
   versions, reconnection and resumable transfers against a loopback peer.
4. **Privacy and trust.** Pairing, identity pinning, safe receive paths,
   staging and clipboard consent or exclusion.
5. **Desktop lifecycle.** FFI contracts, change delivery, window and tray
   recovery, keep-awake ownership and orderly shutdown.
6. **Update integrity.** Release selection, signature, hash, size, installer
   handoff and rollback.

Extend an existing contract test before adding a new one. A bug fix may
already have adequate coverage. Skip wording, wiring and repetitive input
matrices. Name each test as a sentence and give it a `///` contract.
Delete unused helpers.

- Use plain values, injected clocks or paused Tokio time. Wait for readiness
  with a deadline. Avoid fixed sleeps and never mutate the environment in
  parallel unit tests. Share helpers through a non-default `test-support`
  feature enabled by dev-dependencies when other crates need them.
- Keep HID writes, active taps, posted input, `defaults write`, `tccutil`,
  login items, power requests, clipboard access and installer runs out of
  tests. Exercise system effects manually, read-only where possible. The
  dedicated CI power and installer checks run on disposable hosts.
- Use scratch data and receive directories with discovery off and loopback
  only. Never announce or write to Downloads. Widget tests use a fake
  `IsthmusApiClient` and never load Rust.
- The workspace denies `unwrap_used` and `expect_used`. `clippy.toml` exempts
  unit tests. Targets under `tests/` or `examples/` that unwrap use
  `#![allow(clippy::unwrap_used, clippy::expect_used)]`. Document any
  production exception at the site. For other lint exceptions use
  `#[expect(lint, reason = "...")]` on the narrowest item.

Run the [workspace and platform checks](architecture.md#development-workflow).

Adapted from [Liftgate's Rust guide](https://github.com/acking-you/liftgate/blob/72e382890635a7394bdde2906bb62658e0edd67f/docs/2026-11-09-RUST.md)
and the [original agent-kit guide](https://github.com/acking-you/agent-kit/blob/afe17f0b4217959e069a09d0191459dbb227b67f/prompts/language-guides/rust/2026-11-09-RUST.md).
