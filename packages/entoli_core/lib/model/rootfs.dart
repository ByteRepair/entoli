/// The Linux systems Entoli can put on a phone, as data. `rootfs_store.dart`
/// is what fetches one and `sandbox.dart` is what runs commands inside it.
///
/// A list for the reason `voice_model.dart` is one: a distribution Entoli
/// can run is one someone checked the tarball of, so a new entry is a line here
/// rather than anything to discover. Sizes and checksums are exact, so the
/// settings page can say what a row costs before it is fetched and the download
/// can refuse a tarball that is not the one that was checked.
library;

/// One distribution's rootfs, per architecture.
class Rootfs {
  const Rootfs({
    required this.id,
    required this.name,
    required this.version,
    required this.packageManager,
    required this.images,
  });

  /// Stable, and the name of the directory it installs into — renaming one
  /// orphans what a user already downloaded.
  final String id;

  final String name;
  final String version;

  /// How the model installs something once it is in there. Named in the system
  /// prompt, since a whole Linux the model does not know it can add to is a
  /// distribution it will keep working around.
  final String packageManager;

  /// By [LinuxHost.imageKey]: an Android ABI, or iOS's emulator. A key that
  /// is not here is a device this distribution has no build for, which the
  /// settings page says rather than offering a download that cannot work.
  final Map<String, RootfsImage> images;

  RootfsImage? imageFor(String? key) => key == null ? null : images[key];

  /// What the model is told it is on. The architecture is the guest's own name
  /// for it rather than Android's, since that is what `uname -m` in there will
  /// say.
  String describe(String? key) {
    final arch = imageFor(key)?.arch;
    return arch == null ? "$name $version" : "$name $version ($arch)";
  }
}

/// One architecture's tarball.
class RootfsImage {
  const RootfsImage({
    required this.arch,
    required this.url,
    required this.bytes,
    required this.sha256,
  });

  /// What the distribution calls this architecture — `aarch64` where Android
  /// says `arm64-v8a`. In the URL, and in what the model is told.
  final String arch;

  final String url;

  /// What the server will send, exactly. The bar reads it before the first byte
  /// arrives, and a `Content-Length` that disagrees is not treated as news.
  final int bytes;

  /// Checked before anything is unpacked. This is a filesystem full of programs
  /// that will then be run, so it is the one download in the app that is not
  /// merely trusted to have arrived — the same bargain `tool/android/versions.sh`
  /// makes for what is built into the APK.
  final String sha256;
}

/// **Alpine, and one version of it.** It is 4 MB against Debian's 120, it is an
/// official tarball rather than somebody's build of one, it is `.tar.gz` where
/// the alternatives are `.tar.xz` — which the system `tar` on a phone cannot
/// pipe and Dart decodes at a crawl — and `apk` is a package manager from the
/// first command. What it is not is glibc, so a binary someone downloads
/// prebuilt may refuse to run; that is the trade, and a second entry here is
/// what would answer it.
const alpine = Rootfs(
  id: "alpine",
  name: "Alpine Linux",
  version: "3.24.1",
  packageManager: "apk",
  images: {
    "arm64-v8a": _alpineAarch64,
    "armeabi-v7a": RootfsImage(
      arch: "armv7",
      url:
          "https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/armv7/"
          "alpine-minirootfs-3.24.1-armv7.tar.gz",
      bytes: 3176829,
      sha256:
          "50942d567e6ee422c16cb46d5c282ed9d8adc9007c2a483faf4148a18c64ce32",
    ),
    "x86_64": RootfsImage(
      arch: "x86_64",
      url:
          "https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/x86_64/"
          "alpine-minirootfs-3.24.1-x86_64.tar.gz",
      bytes: 3698422,
      sha256:
          "41f73e3cf5fa919b8aa5ca6b30dc48f0da2720776d7423e2a7748211456fe081",
    ),
  },
);

/// Alpine's aarch64 tarball, which Android's arm64 devices and iOS's emulator
/// both run.
const _alpineAarch64 = RootfsImage(
  arch: "aarch64",
  url:
      "https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/"
      "alpine-minirootfs-3.24.1-aarch64.tar.gz",
  bytes: 4023732,
  sha256: "f55a90f69052c5bd6f92cb09a8f47065970830b194c917a006fb94028e721259",
);

/// iOS's Linux: the tarball Android's arm64 devices run, under an id of its own
/// so that an x86 Alpine an older build installed is never run as this one.
const alpineEmulated = Rootfs(
  id: "alpine-arm64",
  name: "Alpine Linux",
  version: "3.24.1",
  packageManager: "apk",
  images: {EmulatedLinux.key: _alpineAarch64},
);

/// Every distribution Entoli knows, which is what an id saved in the settings
/// is looked up in.
const rootfsCatalog = [alpine, alpineEmulated];

/// How this device runs a Linux, if it does: what decides the distributions
/// it is offered, which image of each it downloads, and whether one
/// installed can run anything. One answer per launch, from what the device
/// is and what this build carries. Each terminal environment says which it
/// is, so a new environment can describe its own.
abstract class LinuxHost {
  const LinuxHost();

  /// The distributions this device is offered, the first being the one a
  /// first launch sets up. Empty where it has none.
  List<Rootfs> get catalog;

  /// The one of [catalog] that [id] names, or null: a Linux picked on
  /// another device or an older build may be none this one runs.
  Rootfs? offered(String? id) =>
      catalog.where((rootfs) => rootfs.id == id).firstOrNull;

  /// Which of a distribution's [Rootfs.images] is this device's, or null
  /// where it has none.
  String? get imageKey;

  /// Whether a Linux installed here runs commands.
  bool get runsLinux;

  /// Whether the machine's own shell is where commands run with no Linux
  /// picked: a desktop's. A phone has none to offer, so nothing picked there
  /// is no terminal.
  bool get hasHostShell => false;

  /// Whether commands have somewhere to run with [rootfsId] picked: a Linux
  /// this device offers and runs, or the machine's own shell.
  bool runsCommandsWith(String? rootfsId) =>
      hasHostShell || runsLinux && offered(rootfsId) != null;
}

/// Android, whose Linux runs under the proot this build carries for [abi].
final class ProotLinux extends LinuxHost {
  const ProotLinux(this.abi);

  final String abi;

  @override
  List<Rootfs> get catalog => const [alpine];

  @override
  String get imageKey => abi;

  @override
  bool get runsLinux => true;
}

/// Android, from a build with no proot in it for [abi], or one that could
/// not read the device's ABI (null) to find it: a fault of the APK, which the
/// Terminal page says rather than describing a device that cannot run one.
final class MissingProotLinux extends LinuxHost {
  const MissingProotLinux(this.abi);

  final String? abi;

  @override
  List<Rootfs> get catalog => const [alpine];

  @override
  String? get imageKey => abi;

  @override
  bool get runsLinux => false;
}

/// iOS, whose Linux runs under the in-process emulator, its image keyed apart
/// from every Android ABI.
final class EmulatedLinux extends LinuxHost {
  const EmulatedLinux();

  static const key = "ios";

  @override
  List<Rootfs> get catalog => const [alpineEmulated];

  @override
  String get imageKey => key;

  @override
  bool get runsLinux => true;
}

/// A desktop, whose commands run in the machine's own shell.
final class NoLinux extends LinuxHost {
  const NoLinux();

  @override
  List<Rootfs> get catalog => const [];

  @override
  String? get imageKey => null;

  @override
  bool get runsLinux => false;

  @override
  bool get hasHostShell => true;
}

/// The wire name the guest drivers and the install environment name the
/// distribution's installer by — what `byte-repair-setup.sh` reads. One
/// spelling, shared by `proot.dart` and the Byte Repair store: two wire
/// names kept level by hand is how a setup silently reads "no package
/// manager".
const packageManagerEnvVar = "ENV_PACKAGE_MANAGER";

Rootfs? rootfsById(String? id) {
  for (final entry in rootfsCatalog) {
    if (entry.id == id) return entry;
  }
  return null;
}
