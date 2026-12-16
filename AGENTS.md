# Working on Isthmus

Isthmus brings Windows keyboard and mouse habits to a Mac. The desktop app
also shares files and clipboard text between paired Macs and PCs, keeps a
computer awake and installs verified updates. The CLI drives the input service.

## Engineering rules

**Read and follow the [Rust guide](docs/rust-engineering-guide.md) before
changing Rust.** Keep the [compatibility contracts](docs/architecture.md#compatibility-contracts)
when changing either the app or the workspace.

- **Crates first.** Give each new or growing subsystem a focused workspace
  crate. Keep dependencies one-way. Use modules for small or inseparable
  details. Keep OS APIs in platform adapters and the two desktop runners.
- **Prefer zero-cost abstractions.** Start with trait bounds, borrowing and
  iterators. Justify runtime dispatch and allocation. Keep the event tap
  bounded and allocation-free on pass-through.
- **Test only core contracts.** The [six test categories](docs/rust-engineering-guide.md#tests-and-lints)
  apply across Rust, Flutter and the runners. Extend existing coverage first.
  Use fakes, scratch folders and loopback. Keep tests off the user's system
  settings, input devices, clipboard and network.
- **Change interfaces together.** An operation goes through `isthmus_call_json`.
  Update the Rust op, Dart client interface, implementation, fake and
  [operation table](docs/architecture.md#how-the-ui-talks-to-rust) together.

## User data and system state

Journal HID writes before applying them. Restore only what Isthmus still
owns. Preserve unknown settings, pinned identities and protocol compatibility.
Keep clipboard text private and validate received paths before staging files.
Keep credentials and signing material out of arguments, logs and commits.

## Delivery

Run the [checks for the affected platforms](docs/architecture.md#development-workflow)
and report anything untested. Use short imperative commits. Explain the
change, rationale and verification in the PR. Update paired English and
Chinese pages together and keep the [docs index](docs/README.md) current.
Record visible changes under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md).
Follow the [release procedure](docs/updates.md#making-a-release).

When delegating, name a practical, low-cost model unless the user specifies
one. `CLAUDE.md` links here.

## References

[Architecture](docs/architecture.md) · [Input](docs/keyboard-and-mouse.md) ·
[Sharing](docs/file-sharing.md) · [App](ui/README.md) ·
[CI](.github/workflows/ci.yml) · [Releases](.github/workflows/release.yml)
