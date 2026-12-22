import "package:entoli_core/model/project_folder.dart" show ProjectFolders;
import "package:entoli_core/model/shell.dart" show SandboxHelper, Shell;

/// What this build ships beside the machine's own commands; see "Bundled
/// tools" in `AGENTS.md`.
class Toolset {
  const Toolset({required this.environment, this.names, this.proot});

  final Map<String, String> environment;

  /// Null where this build ships no commands of its own.
  final String? names;

  /// What can run a whole Linux, where this build ships one; here so it is
  /// laid out by the same install as the toolset.
  final Proot? proot;
}

/// Everything needed to run a command inside a downloaded Linux, bar the
/// Linux; see "A whole Linux under proot" in `AGENTS.md`.
class Proot {
  const Proot({
    required this.binary,
    required this.loader,
    required this.tmpDir,
    required this.resolvConf,
    this.loader32,
  });

  final String binary;
  final String loader;

  /// For a guest binary of the other word size, where the architecture has one.
  final String? loader32;

  /// Writable, and both proot's own scratch space and the guest's `/tmp`.
  final String tmpDir;

  /// The host file bound over the guest's `/etc/resolv.conf`, written at every
  /// launch from what Android says the network resolves with.
  final String resolvConf;
}

/// What a command runs under: the executable that ends in the shell, the
/// environment that shell starts with, whose home its `HOME` is, and the
/// sentence the model is told.
class ShellDriver {
  const ShellDriver({
    required this.commandFor,
    required this.environment,
    required this.projectHome,
    required this.description,
    this.guestRoot,
    this.hostToGuestPaths = const {},
    this.includeParentEnvironment = true,
    this.sandboxHelper,
    this.projectFolders,
  });

  /// The executable and its arguments, ending in the shell a command runs in,
  /// built for the chat's own [cwd] and [home].
  final List<String> Function(String cwd, String home, {List<String> readOnly})
  commandFor;

  /// The environment the shell starts with, below the app's and the project's
  /// variables, which still win over it; a guest's, where [commandFor] reaches
  /// a guest.
  final Map<String, String> environment;

  /// Whether a command's `HOME` is the workspace passed to [Shell.start]
  /// rather than the machine's own home directory.
  final bool projectHome;

  /// Where the project workspace appears inside the guest (`/root` for proot),
  /// or null on the machine itself; the file tools translate paths under it
  /// back to the host's.
  final String? guestRoot;

  /// Host path prefixes mapped to their guest equivalents, for translating
  /// the paths the model is told.
  final Map<String, String> hostToGuestPaths;

  /// What the model is told it is operating on, carried by the agent's system
  /// prompt.
  final String description;

  /// Whether the process's own environment is merged under [environment]; a
  /// guest driver does not, since the parent's values are host paths the guest
  /// cannot see.
  final bool includeParentEnvironment;

  /// The confinement a command can be run under, null where the OS offers
  /// none: a guest, whose rootfs is the boundary, and Android, whose per-app
  /// sandbox already bounds it.
  final SandboxHelper? sandboxHelper;

  /// What a project's folder is to commands run under this driver; null where
  /// they cannot reach the host's files, since a guest sees only what it binds
  /// in.
  final ProjectFolders Function(Shell shell)? projectFolders;
}
