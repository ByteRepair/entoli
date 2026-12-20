/// What an environment does with the sandbox half of the permission policy.
/// The policy — the rules' "What it can write to", the sandbox switch and its
/// grants — is offered only where the environment enforces it, and the
/// Terminal page's status card says which, everywhere. What is already set
/// is kept where it is not offered, for when it is again. The rules'
/// approval half is the app's own gate and holds everywhere.
enum Confinement {
  /// Linux's host shell under the Landlock helper.
  landlock,

  /// macOS's host shell under `sandbox-exec`.
  seatbelt,

  /// A phone's host shell, inside the app's own OS sandbox.
  appSandbox,

  /// A downloaded Linux, under proot or the iOS emulator.
  guest,

  /// A desktop host shell with no sandbox: Windows.
  none;

  /// Whether the OS holds every command to the app's own sandbox, a guest
  /// running on a phone alone.
  bool get heldByOs =>
      this == Confinement.appSandbox || this == Confinement.guest;

  /// Whether the sandbox half of the permission policy is enforced here.
  bool get enforcesSandbox =>
      this == Confinement.landlock || this == Confinement.seatbelt;
}
