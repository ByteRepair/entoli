import "shell.dart" show CommandSandbox;
import "tool_arg.dart";

/// What a `bash` call asks for that its sandbox holds back. Everything inside
/// the sandbox runs unjudged, so this is all the approval mode is asked about
/// there. Each is the name of the argument that asks for it.
enum SandboxExit {
  /// The network. Its writes and signals stay confined.
  network,

  /// No sandbox at all.
  unsandboxed;

  /// What the call with [argumentsJson] asks for, out of [offered]. The wider
  /// one where it asks for both.
  static SandboxExit? askedBy(
    String argumentsJson, {
    required List<SandboxExit> offered,
  }) => offered.reversed
      .where((exit) => boolArg(argumentsJson, exit.name))
      .firstOrNull;

  /// What a command confined to [sandbox] runs in once this is granted.
  CommandSandbox? from(CommandSandbox sandbox) => switch (this) {
    network => sandbox.copyWith(network: true),
    unsandboxed => null,
  };
}
