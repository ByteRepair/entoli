/// What an environment does with the sandbox half of the permission policy: the
/// policy is offered only where the environment enforces it, and what is
/// already set is kept where it is not offered.
enum Confinement {
  /// Linux's host shell under the Landlock helper.
  landlock,

  /// macOS's host shell under `sandbox-exec`.
  seatbelt,

  /// A phone's host shell, inside the app's own OS sandbox.
  appSandbox,

  /// A downloaded Linux, under proot or the iOS emulator.
  guest,

  /// Windows's host shell under MXC's ProcessContainer (`wxc-exec`).
  mxc,

  /// A host shell with no sandbox: a Windows build the probe found
  /// unsupported.
  none;

  /// Whether the OS holds every command to the app's own sandbox, a guest
  /// running on a phone alone.
  bool get heldByOs =>
      this == Confinement.appSandbox || this == Confinement.guest;

  bool get enforcesSandbox =>
      this == Confinement.landlock ||
      this == Confinement.seatbelt ||
      this == Confinement.mxc;
}
