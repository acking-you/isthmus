/// What the store was doing when a call failed, so the app can say so in the
/// user's language without the store knowing any words.
enum StoreAction {
  saveSettings,
  applyPreset,
  restore,
  requestPermission,
  openSettingsPane,
  loginItem,
  awake,
  runningApps,
  linkPair,
  linkUnpair,
  linkSend,
  linkTransfer,
  linkRename,
  linkReveal,
  linkReceiveDir,
  linkClipboard,
  translateSave,
  translateKey,
  translateStart,
  translateApps,
}
