# Rust engineering guide

These rules shape the Rust you write or change. They are not a checklist of
things to add. The task comes first, then the [repository rules](../AGENTS.md)
and the workspace lints. Leave unrelated rewrites, dependencies and lint
policy out of a focused patch, and report what you noticed instead. A bullet
that starts with a context (`macOS:`, `Windows:`) applies only there.

## Crates and dependencies

- **Split into crates before you add modules.** A new or growing subsystem
  gets a focused workspace crate. Use a `mod` only for logic that is trivial
  or cannot be separated from its owner. The reasons are practical. Rustc
  compiles independent crates in parallel and starts on a dependent as soon
  as its metadata is ready. An edit rebuilds and retests one small crate and
  what stands on it. A heavy dependency (`tokio`, `snow`, `mdns-sd`,
  `ed25519-dalek`, AppKit) reaches only the crates that name it. A crate's
  `Cargo.toml` also shows at a glance what the code may touch, which a
  module cannot.
- **Know when to split.** Give code its own crate when it has a different
  set of dependencies from its neighbors, when something outside its crate
  wants part of it, when it can be tested without the rest, or when a file
  passes about 800 lines without its tests. Keep together what changes
  together: two crates that always change in one commit are one crate.
- **Name a crate for its job** in the family it belongs to:
  `isthmus-input-engine`, `isthmus-link-wire`, `isthmus-macos-hid`. Start its
  `lib.rs` with a `//!` that says what it decides and what it leaves to
  others. Avoid `common` and `utils`.
- **Extract without breaking callers.** Move the code as it is, in a commit
  of its own, and re-export the moved items at their old paths
  (`pub use isthmus_input_keys as keys;`). Change behavior in a later commit.
- **Point dependencies one way.** To use one item of a large crate, or to
  share a type between two components, move it into a lower crate that both
  use. Break a would-be cycle with a trait in the lower crate that the
  composition root implements and passes in. Neither features nor platforms
  know each other: `isthmus-app` joins the clipboard to the link and the
  translator. Follow the [dependency map](architecture.md#dependencies).
- **Layer each feature the same way.** Data crates (keys, settings, messages)
  sit at the bottom and take no async runtime, socket, file or OS
  dependency. A codec such as `isthmus-link-wire` may use Tokio's I/O traits,
  never a runtime or a socket. Decisions stand
  on them as plain functions over values, tested on any host. OS calls live
  in adapter crates that only carry decisions out. One service crate owns
  the threads and state and joins the layers.
- **Keep executables and the C ABI in leaf packages.** `isthmus-cli` owns the
  command line, and `ui/native/isthmus_ffi` owns the exported symbols and
  leaves every operation to `isthmus-app`. Nothing depends on either. A new
  binary is its own package and owns `main`, the allocator, feature selection
  and any build stamp, so a library never rebuilds for a commit hash.
- **Name the platform in the crate or the folder.** An adapter for one system
  is a crate that is empty elsewhere (`#![cfg(target_os = "macos")]`) and its
  dependents list it under `[target.'cfg(…)'.dependencies]`. A small adapter
  that every system implements keeps one file per system (`macos.rs`,
  `windows.rs`, `other.rs`) behind one signature.
- Declare each dependency once in `[workspace.dependencies]`, with
  `default-features = false` there when any member needs the defaults off.
  Members use `.workspace = true` and add only the features they need. Reserve
  `dep:` features for add-on integrations. Say why in the PR when you add a
  dependency.
- Share test helpers through a non-default `test-support` feature that
  dependents enable in `[dev-dependencies]`. Another crate never sees your
  `#[cfg(test)]` code.
- macOS: use the pinned objc2 family. Mixing in `core-foundation`,
  `core-graphics` or `io-kit-sys` introduces incompatible types. Resolve
  private symbols with `dlsym`, provide a public fallback and limit effects
  to the process lifetime.
- Inherit edition 2024, Rust 1.100.0 and `[lints] workspace = true`. Change
  the toolchain file, `rust-version` and workflow pins together.

## Types and zero-cost abstractions

- **Dispatch statically by default.** Closed sets are enums and seams are
  generics (`KeepAwake<P: Power = SystemPower>`). Reserve `dyn` for stored
  callbacks of different kinds, open registries and a seam that a type
  parameter would spread through the whole app, and say which at the site.
  Write a sendable async trait method as
  `fn op(&self) -> impl Future<Output = T> + Send`. Box it only where the
  type is erased.
- **Borrow and iterate.** Take `&str`, `&[T]` and `impl Iterator`. Return
  iterators or `Cow<'_, str>` where nothing usually changes. Collect only
  what is stored, sorted or walked twice. Share immutable data between
  owners as `Arc<T>`, `Arc<str>` or `Arc<[T]>`.
- **Reuse buffers** in per-event, per-frame and per-file loops (`clear()`,
  `mem::take`). Key caches on exactly the inputs that change the result.
- **Do not build a JSON tree to look inside it.** Deserialize into a typed or
  borrowed struct. For megabytes, stream, or peek with `IgnoredAny` and
  `&RawValue`.
- **Let the types hold the rules.** A value with an invariant gets a
  private-field type with one fallible constructor that decoding also uses
  (`#[serde(try_from = "Raw")]`), or `NonZero<T>`. An id, a code and a path
  are not a `String`.
- **Let the compiler find new cases.** Match your own enums without `_` where
  each variant needs a decision. Destructure `Self` in hand-written equality,
  hashing and merges. Relate constants with
  `const _: () = assert!(A > B, "why");`.
- **Keep the [tap budget](architecture.md#input-and-recovery).** A callback
  that passes an event through takes no lock beyond the snapshot's, allocates
  nothing and calls no Objective-C. A crate boundary stops the compiler from
  inlining a function that is not generic, so mark the small accessors on the
  path `#[inline]`. Measure before and after a change to the tap or the engine
  with `cargo run --release -p isthmus-input-engine --example events`, name
  the machine, and publish only measured figures. Tighten the profile (LTO,
  codegen units) only when that shows a gain, because every release build
  pays for it.

## Errors

- **Return a typed enum from every fallible API**, not `String`, `io::Result`,
  a boxed error or a dependency's type. A variant carries what the caller
  acts on (a path, a device, an operation, a status) and keeps the cause as
  its `source`, which its own message does not repeat. Use `snafu`. Keep
  `thiserror` and `anyhow` out of the workspace.
- **Give each crate its own errors.** A lower crate knows only its own
  failures. The service converts them with `From`, one variant at a time,
  so callers above keep one enum.
- **Keep causes until the edge.** Never flatten one with `to_string()` or
  `format!("{e}")` inside the process, and branch on variants, never on text.
  At the FFI, map to the hand-written `ErrorCode` and an actionable sentence.
  The cause chain goes to the log, and private payloads go to neither.
- **Classify retries on the type** (`is_lost()`, `is_retryable()`), matching
  every variant. Retry only idempotent work, with bounded backoff, inside one
  overall deadline that also bounds each attempt.
- A failed read of existing state reaches the caller. It never becomes the
  defaults.

## Safety and panics

- Use `get`, `split_first`, `split_at_checked` or slice patterns on sizes and
  indices that come from outside. Return an error for what can happen, and
  let `unreachable!` state the invariant that rules a case out.
- Give every `unsafe` block a local `// SAFETY:` and every unsafe function a
  `# Safety` section. Never unwind across the C ABI.
- `Drop` is best-effort, synchronous, non-blocking and never panics. A
  resource whose release can fail also has `close(self) -> Result`. A crash or
  a kill runs no `Drop`, which is why the journal exists.
- Document each public item in full sentences that explain its purpose. A
  module's `//!` says which design was chosen and why.

## Async and concurrency

- A future can be dropped at any `.await`, and `?` returns early. Create the
  `Drop` guard that restores, re-queues or decrements before that point. Hold
  a synchronous lock only for the state change and release it before awaiting.
- Race only cancel-safe futures in `select!`, never a fresh `read_exact` or
  `write_all`. Put cancellation first under `biased;`.
- Own every task and thread and stop them on shutdown. Use a `JoinSet` or a
  tracker. A `spawn_blocking` job needs a flag to check, because a timeout
  only stops the wait. Avoid `block_in_place`.
- Bound whatever buffers data from outside the process: frames, sizes a peer
  chooses, queues, captured output. Decide what a full queue does (wait, drop
  or fail) and never let one slow consumer hold up the others. An unbounded
  channel says at the site what already limits its sender. Wait for state
  with `watch`, and resync after broadcast lag.
- A child process that outlives a call gets its own process group and is
  ended as a group. Null the stdin it does not read and disable prompts.

## Files and wire formats

- Use `isthmus_core::paths` for locations, `instance` for process locks and
  `isthmus-state-file` for JSON state: a missing file is `None`, an unreadable
  one is an error, and a write replaces it atomically through `durable_file`.
- For data another version reads or writes, add fields with
  `#[serde(default)]`, keep unknown keys in a `#[serde(flatten)]` map and give
  string enums a `#[serde(other)]` variant that changes nothing. Reserve
  `deny_unknown_fields` for messages between parts of one build. Keep the
  [settings and protocol rules](architecture.md#data-and-protocols).
- Windows: `std::fs::canonicalize` returns `\\?\` paths that break other tools
  and path equality. Compare and show paths without that prefix.

## Tests and lints

Keep tests few and core. A test guards one of these seven contracts, across
Rust, Flutter and native code. Everything else gets no test.

1. **Input behavior.** Device classification, shortcut decisions, mouse
   behavior and the low-latency tap's safety boundaries.
2. **User-owned state.** Settings compatibility, atomic persistence,
   exclusive ownership, HID merge and recovery after failure.
3. **Peer interoperability.** Discovery decisions, path selection, wire
   versions, reconnection and resumable transfers against a loopback peer.
4. **Privacy and trust.** Pairing, identity pinning, safe receive paths,
   staging, keys, and clipboard consent, exclusion or restoring.
5. **Desktop lifecycle.** FFI contracts, change delivery, window, popup and
   tray recovery, keep-awake ownership and orderly shutdown.
6. **Update integrity.** Release selection, signature, hash, size, installer
   handoff and rollback.
7. **Translation.** Language and direction, the request a service gets,
   finding Liftgate, the popup's steps, and replacing only with a whole
   translation.

Extend an existing contract test before adding one. Skip wording, wiring and
repetitive input matrices. Name each test as a sentence and give it a `///`
contract. Delete helpers that no test uses.
The preview and brand renderers under `ui/test` are tools, not tests.

- Keep a test beside the code it guards, in the crate that decides it, so it
  runs with `cargo test -p` on that crate alone.
- Use plain values, an injected clock or paused Tokio time. Wait for readiness
  with a deadline, never a fixed sleep. Only "nothing happens" may wait out a
  short period. Never change the environment in a
  parallel test.
- Keep HID writes, active taps, posted input, `defaults write`, `tccutil`,
  login items, power requests, clipboard access and installer runs out of
  tests. Exercise system effects by hand, read-only where possible. The
  dedicated CI power and installer checks run on disposable hosts.
- Use scratch data and receive folders with discovery off and loopback only.
  Never announce or write to Downloads. Widget tests use a fake
  `IsthmusApiClient` and never load Rust.
- The workspace denies `unwrap_used` and `expect_used`. `clippy.toml` exempts
  unit tests. Targets under `tests/` or `examples/` that unwrap say so with
  one `#![expect(…, reason = "…")]`. Silence any other lint with
  `#[expect(lint, reason = "…")]` on the narrowest item, never with
  `#[allow]`.

Run the [workspace and platform checks](architecture.md#development-workflow).

Adapted from [Liftgate's Rust guide](https://github.com/acking-you/liftgate/blob/08e286efe0ec657ae62223d35197515923f3f242/docs/2026-11-09-RUST.md)
and the [original agent-kit guide](https://github.com/acking-you/agent-kit/blob/afe17f0b4217959e069a09d0191459dbb227b67f/prompts/language-guides/rust/2026-11-09-RUST.md).
