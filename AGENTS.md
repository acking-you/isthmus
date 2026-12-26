# Working on Isthmus

Isthmus brings Windows keyboard and mouse habits to a Mac. The desktop app
also shares files and clipboard text between paired Macs and PCs, translates
a selection in a popup, keeps a computer awake and installs verified updates.
The CLI drives the input service.

## Engineering rules

**Read and follow the [Rust guide](docs/rust-engineering-guide.md) before
changing Rust.** Keep the [compatibility contracts](docs/architecture.md#compatibility-contracts)
when changing either the app or the workspace.

- **Crates first.** A new or growing subsystem is a focused workspace crate,
  not another `mod` in an existing one. Use a module only for trivial or
  inseparable logic. Keep dependencies one-way, OS calls in the crates named
  for them, and `main` and the C ABI in leaf packages. Code that moves out
  stays importable at its old path.
- **Prefer zero-cost abstractions.** Use generics and trait bounds for static
  dispatch, borrow instead of cloning, and use iterators without intermediate
  collections. Introduce `dyn`, a lock or an allocation only where the
  problem requires it. The event tap is bounded and allocates nothing on
  pass-through.
- **Keep errors typed.** A failure a caller can act on is its own variant with
  its cause attached. Turn it into a code and a sentence once, at the FFI or
  the command line. Never carry it as text or branch on its wording.
- **Test only core contracts.** The [seven test contracts](docs/rust-engineering-guide.md#tests-and-lints)
  apply across Rust, Flutter and the runners. Extend existing coverage first.
  Not every bug fix needs a new test. Use fakes, scratch folders and loopback.
  Keep tests off the user's system settings, input devices, clipboard and
  network.
- **One job per file in Flutter and the runners.** Widgets show state, stores
  own it, and `lib/src/ffi` alone talks to Rust. Follow the
  [app's layers](ui/README.md#the-layers).
- **Change interfaces together.** An operation goes through `isthmus_call_json`.
  Update the Rust op, Dart client interface, implementation, fake and
  [operation table](docs/architecture.md#how-the-ui-talks-to-rust) together.

## User data and system state

Journal HID writes before applying them. Restore only what Isthmus still
owns. Preserve unknown settings, pinned identities and protocol compatibility.
Keep clipboard text private and validate received paths before staging files.
Keep credentials and signing material out of arguments, logs and commits.

## Delivery

Split large work into stages that each build and pass on their own. Keep a
move apart from a change in behavior. Run the
[checks for the affected platforms](docs/architecture.md#development-workflow)
and report anything untested. Use short imperative commits. Explain the
change, rationale and verification in the PR. Update paired English and
Chinese pages together and keep the [docs index](docs/README.md) current.
Record visible changes under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md).
Follow the [release procedure](docs/updates.md#making-a-release).

When delegating, name a practical, low-cost model unless the user specifies
one. `CLAUDE.md` links here.

## References

[Architecture](docs/architecture.md) · [Input](docs/keyboard-and-mouse.md) ·
[Sharing](docs/file-sharing.md) · [Translator](docs/translator.md) ·
[App](ui/README.md) · [CI](.github/workflows/ci.yml) ·
[Releases](.github/workflows/release.yml)
