import "dart:io";

import "package:file/local.dart";
import "package:entoli_core/model/shell.dart";

/// Seatbelt confinement for one command, on a Mac.
///
/// Seatbelt is the kernel sandbox under `sandbox_init(3)`, and
/// `/usr/bin/sandbox-exec` is its front door: it applies a profile to itself
/// and execs the command, which inherits it, and nothing inside can loosen it.
/// That is Landlock's contract — an unprivileged process restricting its own
/// descendants — so this answers the same [SandboxHelper] slot with the same
/// ruleset: read everywhere, write only the workspace, tmp and the granted
/// directories, reach localhost alone unless the network was granted, and
/// signal only its own processes. Nothing changes a live profile; each confined command gets
/// one built from its own [CommandSandbox], which is how a grant made
/// mid-chat reaches the next command.
///
/// `sandbox-exec` is marked deprecated and has been for a decade; Apple's own
/// services still run on the same mechanism. It ships with macOS, so unlike
/// Landlock's helper nothing is compiled — it is probed once, and where it
/// will not apply a profile [prefixFor] answers null and the caller fails
/// the command closed. A process already under App Sandbox cannot take a
/// second profile, which is the probe's other failure.
class SeatbeltSandboxHelper implements SandboxHelper {
  SeatbeltSandboxHelper({this.binary = "/usr/bin/sandbox-exec"});

  final String binary;

  /// Learned once, by trying, for the reason Landlock's compile is.
  bool? _usable;

  @override
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
  }) async {
    if (!await _probe()) return null;
    final writes = sandbox.writes;
    final agents = keyAgentSockets({...Platform.environment, ...environment});
    return [
      binary,
      "-p",
      seatbeltProfile(
        writes.length,
        network: sandbox.network,
        agents: agents.length,
      ),
      for (final (i, path) in writes.indexed) ...[
        "-D",
        "W$i=${realPath(const LocalFileSystem(), path)}",
      ],
      for (final (i, path) in agents.indexed) ...[
        "-D",
        "A$i=${realPath(const LocalFileSystem(), path)}",
      ],
      "--",
    ];
  }

  Future<bool> _probe() async {
    if (_usable != null) return _usable!;
    try {
      final result = await Process.run(binary, [
        "-p",
        seatbeltProfile(0),
        "--",
        "/usr/bin/true",
      ]);
      _usable = result.exitCode == 0;
    } on Exception {
      _usable = false;
    }
    return _usable!;
  }
}

/// Where the programs that hold the user's keys listen: the SSH agent
/// [environment] names and those `~/.ssh/config` does, and GnuPG's. Not its
/// `dirmngr`, which fetches what it is told to.
List<String> keyAgentSockets(Map<String, String> environment) {
  final home = environment["HOME"];
  final gnupg =
      environment["GNUPGHOME"] ?? (home == null ? null : "$home/.gnupg");
  return {
    ?environment["SSH_AUTH_SOCK"],
    if (home != null)
      for (final named in _identityAgents(home))
        ?switch (named) {
          "none" || "SSH_AUTH_SOCK" => null,
          _ when named.startsWith(r"$") => environment[named.substring(1)],
          _ => named.replaceFirst(RegExp("^(~|%d)(?=/)"), home),
        },
    if (gnupg != null)
      for (final name in const ["S.gpg-agent", "S.gpg-agent.ssh", "S.keyboxd"])
        "$gnupg/$name",
  }.where((path) => path.startsWith("/")).toList();
}

Iterable<String> _identityAgents(String home) {
  try {
    return _identityAgent
        .allMatches(File("$home/.ssh/config").readAsStringSync())
        .map((match) => match[1] ?? match[2]!);
  } on FileSystemException {
    return const [];
  }
}

final _identityAgent = RegExp(
  r'^[ \t]*IdentityAgent(?:[ \t]*=[ \t]*|[ \t]+)(?:"([^"\n]+)"|(\S+))',
  caseSensitive: false,
  multiLine: true,
);

/// The profile for [writes] granted directories, read from parameters `W0`
/// onward. The paths travel as `-D` parameters rather than in the source, so
/// a quote or a bracket in a directory name cannot change what the profile
/// says. A parameter the profile names and the command line does not is a
/// profile error, which is why the count is the profile's.
///
/// `subpath` grants a file as well as a directory, so a rule naming a file
/// needs no case of its own. The devices are where commands throw output away
/// or talk to their terminal; writing to them grants nothing a file would.
///
/// A unix socket is a way to have a program outside do the work (Docker's, for
/// one), so only those in the granted directories open, the [agents] at the
/// parameters `A0` onward, which sign and run nothing, and with [network] the
/// resolver's. A terminal multiplexer or an editor keeps its own in a granted
/// temp folder, and is refused there. Opening an app, scripting one and
/// submitting a launchd job are the same way out.
String seatbeltProfile(int writes, {bool network = false, int agents = 0}) {
  final granted = [for (var i = 0; i < writes; i++) '(subpath (param "W$i"))'];
  final files = [
    ...granted,
    '(literal "/dev/null")',
    '(literal "/dev/zero")',
    '(literal "/dev/dtracehelper")',
    r'(regex #"^/dev/tty")',
    r'(regex #"^/dev/fd/")',
  ];
  final hosts = network ? "*:*" : "localhost:*";
  final sockets = [
    ...granted,
    if (network) '(literal "/private/var/run/mDNSResponder")',
    for (var i = 0; i < agents; i++) '(literal (param "A$i"))',
  ];
  return """
(version 1)
(allow default)
(deny file-write*)
(allow file-write*
  ${files.join("\n  ")})
(deny network*)
(allow network-bind network-inbound (local ip "$hosts"))
(allow network-outbound (remote ip "$hosts"))
${[
    for (final socket in sockets) ...["(allow network-bind network-inbound (local unix-socket $socket))", "(allow network-outbound (remote unix-socket $socket))"],
  ].join("\n")}
(deny file-write* $_servers)
(deny network-outbound (remote unix-socket $_servers))
(deny signal)
(allow signal (target same-sandbox))
(deny lsopen)
(deny appleevent-send)
(deny job-creation)
""";
}

/// Where tmux, screen, zellij and Emacs listen in the temp folders.
const _servers =
    r'(regex #"^/private/(tmp|var/folders/.+)/'
    r'(tmux-[0-9]+|u?screens|\.screen|zellij-[0-9]+|emacs[0-9]+)(/|$)")';
