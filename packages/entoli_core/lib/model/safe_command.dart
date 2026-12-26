/// How much of a command's effect its own text proves, decided per segment
/// before anything asks a model or a human. Where [ShellCommandAnalysis]
/// answers "can this parse be answered for at all", this answers the narrower
/// question: is this segment provably non-modifying, and is it a fetch the
/// network rules cover. The safe side is deterministic, so a segment it cannot
/// fully parse stands down to the banner path.
library;

import "shell_command_analysis.dart" show plainCommand;

/// Programs whose every flag is a read, so any invocation of one is
/// non-modifying apart from its redirects. Deliberately small: anything with
/// a mode-set, output-file or execute-capable flag is guarded or absent.
const nonModifyingPrograms = {
  "ls",
  "cd",
  "cat",
  "head",
  "tail",
  "wc",
  "which",
  "type",
  "diff",
  "stat",
  "du",
  "df",
  "pwd",
  "echo",
  "printf",
  "true",
  "sleep",
  "uname",
  "whoami",
  "id",
  "basename",
  "dirname",
  "realpath",
  "readlink",
  "tree",
  "free",
  "lscpu",
  "lsblk",
  "grep",
  "egrep",
  "fgrep",
  "printenv",
  "comm",
  "cmp",
  "cut",
  "paste",
  "tr",
  "uniq",
  "cksum",
  "md5sum",
  "sha1sum",
  "sha256sum",
  "sha512sum",
  "nl",
  "tac",
  "rev",
  "whereis",
  // Guarded below.
  "sort",
  "find",
  "file",
  "date",
  "shuf",
  "rg",
  "fd",
  "dmesg",
  "false",
  "test",
  "seq",
  "expr",
  "nproc",
  "uptime",
  "arch",
  "groups",
  "tty",
  "locale",
  "getconf",
  "ps",
  "pgrep",
  "lsof",
  "who",
  "od",
  "hexdump",
  "strings",
  "base64",
  "base32",
  "sha224sum",
  "sha384sum",
  "b2sum",
  "sum",
  "column",
  "fold",
  "fmt",
  "expand",
  "unexpand",
  "join",
  "numfmt",
  "jq",
  "nm",
  "objdump",
  "readelf",
  "size",
  "locate",
  "lsmod",
  "lspci",
  "lsusb",
  "cal",
};

/// Programs non-modifying only when none of these words appear among their
/// arguments — the write-, execute- or set-capable flags of otherwise safe
/// tools. A listed flag present means the segment is not proven read-only.
const guardedFlags = <String, Set<String>>{
  "sort": {"-o", "--output", "--compress-program"},
  "tree": {"-o"},
  "file": {"-m", "--magic-file", "-f", "--files-from", "-C", "--compile"},
  "date": {"-s", "--set"},
  "shuf": {"-o", "--output"},
  // Each runs a program it is handed.
  "rg": {"--pre"},
  "fd": {"-x", "--exec", "-X", "--exec-batch"},
  "dmesg": {
    "-c",
    "-C",
    "--clear",
    "--read-clear",
    "-D",
    "--console-off",
    "-E",
    "--console-on",
    "-n",
    "--console-level",
  },
  "find": {
    "-delete",
    "-exec",
    "-execdir",
    "-ok",
    "-okdir",
    "-fprintf",
    "-fprint",
    "-fprint0",
    "-fls",
    "-files0-from",
  },
};

/// The read-only subcommands of `git`. The command carries its own guards:
/// flags and sub-sub-commands of these that write are in [gitGuardedArgs],
/// and the two whose bare positional argument creates a thing — `git branch
/// feature`, `git tag v1` — take the positional rule in [plainGitUse].
const _gitNonModifyingSubcommands = {
  "status",
  "log",
  "diff",
  "show",
  "rev-parse",
  "blame",
  "describe",
  "ls-files",
  "ls-remote",
  "ls-tree",
  "cat-file",
  "merge-base",
  "rev-list",
  "check-ignore",
  "shortlog",
  "diff-tree",
  "for-each-ref",
  "show-ref",
  "name-rev",
  "symbolic-ref",
  "reflog",
  "remote",
  "branch",
  "tag",
  "worktree",
  "help",
  "version",
  "count-objects",
};

/// Git arguments that make a read-only-subcommand segment mutating: the
/// sub-sub-commands and flags that write refs, config or the index.
const gitGuardedArgs = {
  "branch": {
    "-d",
    "-D",
    "-m",
    "-M",
    "-c",
    "-C",
    "-u",
    "-f",
    "--edit-description",
    "--force",
    "--delete",
    "--set-upstream-to",
    "--unset-upstream",
  },
  "tag": {"-a", "-s", "-d", "-f", "-m", "-F", "--force"},
  "diff": {"--output"},
  "log": {"--output"},
  "show": {"--output"},
  "rev-list": {"--output"},
  "shortlog": {"--output"},
  "diff-tree": {"--output"},
  "reflog": {"delete", "-delete", "expire"},
  // Re-running `git init` on an existing repository copies the template's
  // files — the hooks the wholesale grant covers — and a vouch would do it
  // without a banner.
  "init": {"--template"},
  "remote": {
    "add",
    "remove",
    "rename",
    "set-url",
    "set-head",
    "set-branches",
    "prune",
    "update",
  },
  "worktree": {"prune", "remove", "lock", "unlock", "move", "repair"},
};

/// Whether any of [args] trips [guards] — the flags' plain forms and their
/// `--flag=value` spellings. One predicate for every reader of the guard
/// tables, so the flag tables cannot mean two things to two callers.
bool anyGuardedArg(Set<String>? guards, Iterable<String> args) {
  if (guards == null) return false;
  return args.any(
    (w) => guards.contains(w) || guards.any((g) => w.startsWith("$g=")),
  );
}

/// The fetcher family: shell programs whose work is reaching a host, so a
/// segment starting with one of these is consulted under the same rules the
/// `webfetch` tool answers to. Package managers are deliberately absent —
/// their network half comes attached to installs, which are mutations.
const fetchFamilyPrograms = {"curl", "wget", "wget2", "http", "https"};

/// How much one segment's effect is proven by its own text.
enum SegmentReach {
  /// Reads something and writes nothing the parse could name outside the
  /// exempted descriptors — nothing left to ask about.
  nonModifying,

  /// A [fetchFamilyPrograms] program: consulted under the network rules
  /// with [SegmentProfile.url].
  network,

  /// Everything else — the banner path decides, whatever the mode.
  other,
}

/// One segment's answer. [modelable] false means the words could not be read
/// as plain ones — an expansion, a substitution, an unbalanced quote — and
/// the segment stands down; nothing downstream vouches for what it cannot
/// tokenize.
class SegmentProfile {
  const SegmentProfile._(this.reach, {this.modelable = true, this.url});

  /// The parse failed: treat as [SegmentReach.other] everywhere.
  const SegmentProfile.unmodeled()
    : this._(SegmentReach.other, modelable: false);

  final bool modelable;

  final SegmentReach reach;

  /// The URL for a [SegmentReach.network] segment, scheme-normalized so the
  /// same consult takes it whatever spelling named the host.
  final String? url;
}

/// Classifies [segment] as the whole-command parse reads it
/// ([plainCommand]), so a quote, a redirect or a here-document means the same
/// here as there, and stands down on everything it cannot name.
SegmentProfile profileSegment(String segment) {
  final read = plainCommand(segment);
  if (read == null || read.words.isEmpty) {
    return const SegmentProfile.unmodeled();
  }
  final words = read.words;
  final program = words.first.toLowerCase();
  if (read.writes.any((target) => !_throwaway.contains(target))) {
    // A redirect to a file the segment names is a write this layer sees —
    // the exemptions are what every command throws output away through.
    return const SegmentProfile._(SegmentReach.other);
  }
  if (fetchFamilyPrograms.contains(program)) {
    final url = fetchUrls(words).firstOrNull;
    if (url == null) {
      return const SegmentProfile._(SegmentReach.other);
    }
    return SegmentProfile._(SegmentReach.network, url: url);
  }
  if (program == "env" && words.length == 1) {
    return const SegmentProfile._(SegmentReach.nonModifying);
  }
  if (program == "git") {
    return _gitProfile(_gitWords(words));
  }
  if (program == "sed") {
    return SegmentProfile._(
      _sedReadsOnly(words) ? SegmentReach.nonModifying : SegmentReach.other,
    );
  }
  // `uniq IN OUT` writes OUT; with one file or none it only reads.
  if (program == "uniq" &&
      words.skip(1).where((w) => !w.startsWith("-")).length > 1) {
    return const SegmentProfile._(SegmentReach.other);
  }
  if (nonModifyingPrograms.contains(program) &&
      !anyGuardedArg(guardedFlags[program], words.skip(1))) {
    return const SegmentProfile._(SegmentReach.nonModifying);
  }
  return const SegmentProfile._(SegmentReach.other);
}

/// Whether `sed` [words] only print: every script one [_sedScript] matches,
/// and no option but the ones that change how it reads. An allowlist, since
/// a script can write files (`w`, `s///w`) and run programs (`e`, `s///e`)
/// and `-i` is spelled many ways. An option after the first operand is one
/// to GNU and a file to BSD, so it stands down.
bool _sedReadsOnly(List<String> words) {
  final scripts = <String>[];
  var i = 1;
  for (; i < words.length && words[i].startsWith("-"); i++) {
    final word = words[i];
    if (_sedFlags.hasMatch(word)) continue;
    if (!_sedScriptFlag.hasMatch(word) || i + 1 >= words.length) return false;
    scripts.add(words[++i]);
  }
  if (scripts.isEmpty) {
    if (i >= words.length) return false;
    scripts.add(words[i++]);
  }
  return scripts.every(_sedScript.hasMatch) &&
      !words.skip(i).any((w) => w.startsWith("-"));
}

final _sedFlags = RegExp(r"^(-[nErsuz]+|--quiet|--silent)$");
final _sedScriptFlag = RegExp(r"^(-[nErsuz]*e|--expression)$");

/// Commands that print, delete, quit or substitute, each under at most two
/// addresses: `1,80p`, `/a/,/b/p;$d`, `s/x/y/gp`. No part can match the same
/// text two ways, so a script it refuses takes no longer than one it takes.
final _sedScript = () {
  // A bracket holding the delimiter ends in one sed and not in another, so
  // none is read here.
  String regex(String end) =>
      "(?:(?!$end)"
      r"[^\\\[\n]|\\.|\[(?:\^|(?!\^))(?:\]|(?!\]))(?:\[:[a-z]+:\]|"
      "(?!$end)"
      r"[^\[\]\\\n])*\])*"
      "$end";
  final address =
      r"(?:\d+(?:~\d+)?|\$|/"
      "${regex("/")}I?)";
  final substitute =
      "s([/|#,:@])${regex(r"\1")}"
      r"(?:(?!\1)[^\\\n]|\\.)*\1[gpI0-9]*";
  final command =
      "(?:$address"
      r"\s*(?:,\s*"
      "(?:$address"
      r"|[+~]\d+)\s*)?(?:!\s*)?)?"
      "(?:[pdq=]|$substitute)";
  return RegExp(
    r"^\s*(?:"
    "$command"
    r"[ \t]*(?:[;\n]\s*|$))+$",
  );
}();

/// Whether [segment] is proven to read and write nothing: the one answer to
/// "only reads" that the sandbox's rules and the read-only shell share.
bool readsOnly(String segment) {
  final profile = profileSegment(segment);
  return profile.modelable && profile.reach == SegmentReach.nonModifying;
}

/// Whether [segment] could reach a host: not proven non-modifying, or a git
/// command that asks a remote (`git ls-remote`, `git remote show`) though it
/// writes nothing — "reads only" is not "offline". With [profile] supplied,
/// [segment] need not be profiled again.
bool reachesNetwork(String segment, [SegmentProfile? profile]) {
  final read = profile ?? profileSegment(segment);
  if (!read.modelable || read.reach != SegmentReach.nonModifying) return true;
  final words = plainCommand(segment)?.words;
  if (words == null || words.isEmpty || words.first.toLowerCase() != "git") {
    return false;
  }
  final git = _gitWords(words);
  if (git.length < 2) return false;
  final sub = git[1].toLowerCase();
  return sub == "ls-remote" ||
      (sub == "remote" && git.length > 2 && git[2].toLowerCase() == "show");
}

/// Whether `git` [words] are a plain use of one of [subcommands]: no `-c`
/// (configuration in the command decides what later git tools run), no
/// guarded argument, and no bare name after `branch` or `tag` — `git branch
/// feature` writes a ref as surely as `-d` deletes one, and the guard table
/// cannot name a shape a flag never carries. [words] are [_gitWords]'.
bool plainGitUse(List<String> words, Set<String> subcommands) {
  if (words.length < 2) return false;
  final sub = words[1].toLowerCase();
  if (!subcommands.contains(sub)) return false;
  final tail = words.skip(2);
  if (anyGuardedArg(gitGuardedArgs[sub], tail)) return false;
  return !((sub == "branch" || sub == "tag") &&
      tail.any((w) => !w.startsWith("-")));
}

/// `git` [words] less the options before the subcommand that only say where
/// to look and how to print: `git -C dir log` is `git log` after a `cd`.
List<String> _gitWords(List<String> words) {
  var i = 1;
  while (i < words.length) {
    if (words[i] == "-C" && i + 1 < words.length) {
      i += 2;
    } else if (words[i] == "--no-pager") {
      i++;
    } else {
      break;
    }
  }
  return [words.first, ...words.skip(i)];
}

/// [words] are [_gitWords]'.
SegmentProfile _gitProfile(List<String> words) {
  if (!plainGitUse(words, _gitNonModifyingSubcommands)) {
    return const SegmentProfile._(SegmentReach.other);
  }
  final sub = words[1].toLowerCase();
  final tail = words.sublist(2);
  // A second-level subcommand reads: `remote add`, `worktree remove`, and
  // `symbolic-ref` with a target all write through the guard list; the read
  // shapes name nothing to write to.
  if (sub == "symbolic-ref" && tail.length >= 2) {
    return const SegmentProfile._(SegmentReach.other);
  }
  if (sub == "worktree" && tail.isNotEmpty && tail.first != "list") {
    return const SegmentProfile._(SegmentReach.other);
  }
  return const SegmentProfile._(SegmentReach.nonModifying);
}

/// Output every command throws away through: no write.
const _throwaway = {"/dev/null", "/dev/stdout", "/dev/stderr"};

final _scheme = RegExp(r"^[a-zA-Z][a-zA-Z0-9+.-]*://");

/// The URLs of a fetcher's [words]: the arguments that name one by scheme,
/// then — the family's bare-host shape, `curl example.com` — those that could
/// be a host, spelled with the scheme the family itself defaults to. Empty
/// where none is confidently nameable.
List<String> fetchUrls(List<String> words) {
  final arguments = words.skip(1);
  return [
    ...arguments.where(_scheme.hasMatch),
    for (final word in arguments)
      if (!_scheme.hasMatch(word) &&
          !word.startsWith("-") &&
          word != words.first &&
          (word.contains(".") || word.contains(":")))
        "http://$word",
  ];
}
