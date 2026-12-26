/// Where the popup is between a press of the shortcut and its close.
enum PopupPhase {
  /// Out of sight, holding no text.
  closed,

  /// Nothing was selected: the user types, pastes or takes the clipboard.
  input,

  /// A very long text waits for the user's word.
  confirm,

  /// Liftgate is being started.
  starting,

  /// Sent, with nothing back yet.
  waiting,
  streaming,
  done,
  failed,
}
