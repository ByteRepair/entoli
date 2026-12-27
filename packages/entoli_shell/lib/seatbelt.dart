import "dart:io";

import "package:file/local.dart";
import "package:entoli_core/model/shell.dart";

/// Seatbelt confinement for one command, on a Mac: `/usr/bin/sandbox-exec`
/// applies a profile to itself and execs the command, probed once, with each
/// confined command getting one built from its own [CommandSandbox].
class SeatbeltSandboxHelper implements SandboxHelper {
  SeatbeltSandboxHelper({this.binary = "/usr/bin/sandbox-exec"});

  final String binary;

  /// Learned once, by trying, for the reason Landlock's compile is.
  bool? _usable;

  @override
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
    String? cwd,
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
/// [environment] names and those `~/.ssh/config` does, and GnuPG's, not its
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

/// The profile for [writes] granted directories, read from `-D` parameters
/// `W0` onward, so a quote or a bracket in a directory name cannot change
/// what the profile says; a parameter the profile names and the command line
/// omits is a profile error.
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
