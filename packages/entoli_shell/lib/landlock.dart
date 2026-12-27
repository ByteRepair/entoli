import "dart:async";
import "dart:io";

import "package:path/path.dart" as p;
import "package:entoli_core/model/shell.dart";

/// Confinement for one command on a Linux machine: Landlock for what it may
/// write and signal, and namespaces for what it may reach.
///
/// Landlock is a kernel security module a process uses to restrict its own
/// descendants, unprivileged and for good. The ruleset is the allowlist
/// shape: read everywhere, write only the workspace, tmp and the granted
/// directories, so `$HOME`'s profile files fall outside it without being
/// named. Its scopes keep signals and abstract sockets inside the sandbox.
///
/// Its network rules name ports and not addresses, so "localhost and nothing
/// else" is a network namespace of the command's own, with only a loopback in
/// it. That loopback is the command's too: a server another command started
/// is not on it. A mount namespace hides the sockets that would do the
/// command's work outside, D-Bus, systemd, Docker and X11 among them.
///
/// A small C helper, compiled once into the app's cache directory, sets this
/// up and execs the command's shell: what restricts must be the command's
/// ancestor, and the app itself must not be restricted.
///
/// Linux 6.12 (Landlock ABI 6) with unprivileged user namespaces is what it
/// takes. Anywhere else the command is not run: [prefixFor] answers null with
/// no compiler, and the helper exits 91 saying what is missing.
class LandlockSandboxHelper implements SandboxHelper {
  LandlockSandboxHelper({required this.cacheDir});

  /// Where the compiled helper lives, beside the app's other laid-out tools.
  final String cacheDir;

  static const _binaryName = "entoli-landlock";

  String? _binary;

  /// Whether the compile was tried: a machine without a compiler pays one
  /// failed attempt, then fails closed.
  bool _attempted = false;

  @override
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
    String? cwd,
  }) async {
    final binary = await _ensureBinary();
    if (binary == null) return null;
    return [
      binary,
      "exec",
      "--workspace",
      sandbox.workspace,
      if (sandbox.tmp != null) ...["--tmp", sandbox.tmp!],
      for (final dir in sandbox.extraWrites) ...["--write", dir],
      if (sandbox.network) "--network",
      "--",
    ];
  }

  /// Compiles the helper the first command that needs it, from the source
  /// embedded below. `cc` is what every desktop Linux that runs this app
  /// has; the answer is cached for the app's lifetime, and a failed compile
  /// is remembered the same way — the caller sees null and fails closed.
  Future<String?> _ensureBinary() async {
    if (_binary != null) return _binary;
    if (_attempted) return null;
    _attempted = true;
    final binaryPath = p.join(cacheDir, _binaryName);
    try {
      final dir = Directory(cacheDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final sourcePath = "$binaryPath.c";
      File(sourcePath).writeAsStringSync(helperSource);
      final result = await Process.run("cc", [
        "-O2",
        "-o",
        binaryPath,
        sourcePath,
      ]);
      if (result.exitCode != 0 || !File(binaryPath).existsSync()) return null;
      _binary = binaryPath;
      return binaryPath;
    } on Exception {
      return null;
    }
  }
}

/// The helper's source, compiled by [LandlockSandboxHelper._ensureBinary].
const helperSource = r"""
/* entoli-landlock: run a command confined: read everywhere, write only the
 * paths given, signal only its own processes, reach only localhost. Usage:
 *   entoli-landlock exec --workspace DIR [--tmp DIR]
 *                    [--write DIR]... [--network] -- CMD...
 * Exit 91 where the confinement cannot be set up; the caller fails closed.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/landlock.h>
#include <net/if.h>
#include <sched.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

/* Linux 6.12, the first whose Landlock scopes signals. */
#define NEEDED_ABI 6

/* Spelled out for kernel headers older than the running kernel. */
#define ACCESS_FS_TRUNCATE (1ULL << 14)
#define SCOPE_ABSTRACT_UNIX_SOCKET (1ULL << 0)
#define SCOPE_SIGNAL (1ULL << 1)
struct ruleset_attr {
  __u64 handled_access_fs;
  __u64 handled_access_net;
  __u64 scoped;
};

#define READ_RIGHTS (LANDLOCK_ACCESS_FS_EXECUTE | \
    LANDLOCK_ACCESS_FS_READ_FILE | LANDLOCK_ACCESS_FS_READ_DIR)
#define FILE_WRITE_RIGHTS (LANDLOCK_ACCESS_FS_WRITE_FILE | ACCESS_FS_TRUNCATE)
/* Every right the ruleset decides about; one left out is granted everywhere.
 * REFER is left out, and the kernel then refuses it: its rules are pairwise,
 * and tools fall back to a copy. */
#define ALL_RIGHTS (READ_RIGHTS | FILE_WRITE_RIGHTS | \
    LANDLOCK_ACCESS_FS_REMOVE_DIR | LANDLOCK_ACCESS_FS_REMOVE_FILE | \
    LANDLOCK_ACCESS_FS_MAKE_CHAR | LANDLOCK_ACCESS_FS_MAKE_DIR | \
    LANDLOCK_ACCESS_FS_MAKE_REG | LANDLOCK_ACCESS_FS_MAKE_SYM | \
    LANDLOCK_ACCESS_FS_MAKE_BLOCK | LANDLOCK_ACCESS_FS_MAKE_SOCK | \
    LANDLOCK_ACCESS_FS_MAKE_FIFO)

static void fail(const char *what) {
  fprintf(stderr, "entoli-landlock: not run, the sandbox could not be set up: "
                  "%s: %s\n", what, strerror(errno));
  exit(91);
}

static void write_file(const char *path, const char *format, ...) {
  char text[64];
  va_list args;
  va_start(args, format);
  int length = vsnprintf(text, sizeof(text), format, args);
  va_end(args);
  int fd = open(path, O_WRONLY | O_CLOEXEC);
  if (fd < 0 || write(fd, text, length) != length) fail(path);
  close(fd);
}

/* Namespaces of the command's own, in which it is still the same user. */
static void enter_namespaces(int network) {
  uid_t uid = getuid();
  gid_t gid = getgid();
  if (unshare(CLONE_NEWUSER | CLONE_NEWNS | (network ? 0 : CLONE_NEWNET)) != 0)
    fail("unprivileged user namespaces");
  write_file("/proc/self/setgroups", "deny");
  write_file("/proc/self/uid_map", "%u %u 1", uid, uid);
  write_file("/proc/self/gid_map", "%u %u 1", gid, gid);
  if (mount(NULL, "/", NULL, MS_REC | MS_SLAVE, NULL) != 0)
    fail("unprivileged user namespaces");
}

/* A new network namespace has a loopback, and it is down. */
static void raise_loopback(void) {
  struct ifreq request;
  memset(&request, 0, sizeof(request));
  strcpy(request.ifr_name, "lo");
  request.ifr_flags = IFF_UP;
  int fd = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (fd < 0 || ioctl(fd, SIOCSIFFLAGS, &request) != 0) fail("loopback");
  close(fd);
}

/* Covers path with nothing, where it exists. */
static void hide(const char *path) {
  struct stat st;
  if (stat(path, &st) != 0) return;
  int hidden = S_ISDIR(st.st_mode)
      ? mount("tmpfs", path, "tmpfs", MS_NOSUID | MS_NODEV | MS_NOEXEC,
              "size=0,mode=555")
      : mount("/dev/null", path, NULL, MS_BIND, NULL);
  if (hidden != 0) fail(path);
}

/* What would run something outside the sandbox for whoever asks: a bus, a
 * container or machine manager, a terminal or editor left open. */
static void hide_brokers(void) {
  static const char *const shared[] = {
    "/run/dbus", "/run/systemd/private", "/run/docker.sock", "/run/podman",
    "/run/containerd", "/run/libvirt", "/run/incus", "/var/lib/incus",
    "/var/lib/lxd", "/var/snap/lxd/common/lxd", "/run/screen", "/run/screens",
    "/tmp/screens", "/tmp/.X11-unix",
  };
  static const char *const own[] = {
    "/run/user/%u/bus", "/run/user/%u/systemd", "/run/user/%u/docker.sock",
    "/run/user/%u/podman", "/run/user/%u/libvirt", "/run/user/%u/zellij",
    "/run/user/%u/emacs", "/tmp/tmux-%u", "/tmp/zellij-%u", "/tmp/emacs%u",
  };
  for (size_t i = 0; i < sizeof(shared) / sizeof(*shared); i++)
    hide(shared[i]);
  for (size_t i = 0; i < sizeof(own) / sizeof(*own); i++) {
    char path[64];
    snprintf(path, sizeof(path), own[i], getuid());
    hide(path);
  }
  const char *home = getenv("HOME");
  if (home) {
    char path[PATH_MAX];
    snprintf(path, sizeof(path), "%s/.screen", home);
    hide(path);
  }
}

static int new_ruleset(void) {
  int abi = syscall(SYS_landlock_create_ruleset, NULL, 0,
                    LANDLOCK_CREATE_RULESET_VERSION);
  if (abi < NEEDED_ABI) {
    fprintf(stderr, "entoli-landlock: not run, the sandbox needs Linux 6.12 "
                    "with Landlock (ABI %d, found %d)\n", NEEDED_ABI, abi);
    exit(91);
  }
  struct ruleset_attr attr = {
    .handled_access_fs = ALL_RIGHTS,
    .scoped = SCOPE_ABSTRACT_UNIX_SOCKET | SCOPE_SIGNAL,
  };
  int ruleset = syscall(SYS_landlock_create_ruleset, &attr, sizeof(attr), 0);
  if (ruleset < 0) fail("create ruleset");
  return ruleset;
}

static void allow(int ruleset, const char *path, __u64 rights) {
  struct landlock_path_beneath_attr rule = { .allowed_access = rights };
  rule.parent_fd = open(path, O_PATH | O_CLOEXEC);
  if (rule.parent_fd < 0 ||
      syscall(SYS_landlock_add_rule, ruleset, LANDLOCK_RULE_PATH_BENEATH,
              &rule, 0) != 0)
    fail(path);
  close(rule.parent_fd);
}

/* The kernel refuses directory rights on a file, so a file gets its own. */
static void allow_writes(int ruleset, const char *path) {
  struct stat st;
  int file = stat(path, &st) == 0 && !S_ISDIR(st.st_mode);
  allow(ruleset, path, file ? FILE_WRITE_RIGHTS : ALL_RIGHTS);
}

int main(int argc, char **argv) {
  static const char usage[] =
      "usage: entoli-landlock exec --workspace DIR [--tmp DIR]"
      " [--write DIR]... [--network] -- CMD...\n";
  const char *writes[argc > 0 ? argc : 1];
  const char *workspace = NULL;
  int count = 0, network = 0, i = 2;
  if (argc < 2 || strcmp(argv[1], "exec") != 0) {
    fputs(usage, stderr);
    return 2;
  }
  for (; i < argc && strcmp(argv[i], "--") != 0; i++) {
    if (!strcmp(argv[i], "--network")) { network = 1; continue; }
    if (i + 1 >= argc) { fputs(usage, stderr); return 2; }
    const char *name = argv[i], *value = argv[++i];
    if (!strcmp(name, "--workspace")) writes[count++] = workspace = value;
    else if (!strcmp(name, "--tmp") || !strcmp(name, "--write"))
      writes[count++] = value;
    else { fputs(usage, stderr); return 2; }
  }
  if (!workspace || i + 1 >= argc) { fputs(usage, stderr); return 2; }

  int ruleset = new_ruleset();
  enter_namespaces(network);
  if (!network) raise_loopback();
  hide_brokers();

  allow(ruleset, "/", READ_RIGHTS);
  allow(ruleset, "/dev/null", FILE_WRITE_RIGHTS);
  for (int w = 0; w < count; w++) allow_writes(ruleset, writes[w]);

  /* Required before restrict_self, and what stops a setuid program from
   * leaving the ruleset. */
  if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0) fail("no_new_privs");
  if (syscall(SYS_landlock_restrict_self, ruleset, 0) != 0) fail("restrict");
  close(ruleset);

  char **cmd = &argv[i + 1];
  execvp(cmd[0], cmd);
  fprintf(stderr, "entoli-landlock: exec %s: %s\n", cmd[0], strerror(errno));
  return 127;
}
""";
