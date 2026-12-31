/// The release the app can update itself to from the three desktops, and the
/// pieces of the check every platform side shares. The platform half — where
/// a download is staged and what putting it in place means here — is
/// `core/platform/update.dart`; this file is what every side agrees on.
library;

import "package:http/http.dart" as http;

/// The repository the check looks at. `releases/latest` answers with a
/// redirect whose target names the newest release tag.
const updateRepo = "ByteRepair/entoli";

Uri latestReleaseUrl([String repo = updateRepo]) =>
    Uri.https("github.com", "/$repo/releases/latest");

/// The release assets, named after the app rather than the version so the same
/// names serve every release; the updater skips a release that renames one.
const appImageAsset = "entoli-x86_64.AppImage";
const dmgAsset = "entoli-arm64.dmg";
const msiAsset = "entoli-installer.msi";

/// Which of the three desktops this build replaces itself as. The asset name
/// follows from it, and so does [available].
enum UpdateFlavour { linux, macos, windows }

String assetFor(UpdateFlavour flavour) => switch (flavour) {
  UpdateFlavour.linux => appImageAsset,
  UpdateFlavour.macos => dmgAsset,
  UpdateFlavour.windows => msiAsset,
};

String assetDownloadUrl(String tag, String asset) =>
    "https://github.com/$updateRepo/releases/download/$tag/$asset";

/// Whether [release] names a newer build than [current] does. Both are
/// dot-separated numbers; a leading `v`, a pre-release suffix and anything
/// after `-` or `+` are cut first, so a short part and a missing one both
/// count as zero. Equal is not newer, and neither is a parse that answers
/// nothing — an update never goes down.
bool versionIsNewer(String current, String release) {
  final a = versionParts(current);
  final b = versionParts(release);
  for (var i = 0; i < a.length || i < b.length; i++) {
    final left = a.length > i ? a[i] : 0;
    final right = b.length > i ? b[i] : 0;
    if (left != right) return right > left;
  }
  return false;
}

/// The numbers one version string counts as. Leading digits per part, since a
/// part the parser cannot read is not a version this app shipped.
List<int> versionParts(String version) {
  final core = version
      .replaceFirst(RegExp("^v", caseSensitive: false), "")
      .split(RegExp("[-+]"))
      .first;
  return [for (final part in core.split(".")) int.tryParse(part) ?? 0];
}

/// The tag a `releases/latest` redirect points at, or null where it does not:
/// the segment after the path's `tag/`.
String? latestTagOf(Uri location) {
  const marker = "/tag/";
  final at = location.path.indexOf(marker);
  if (at < 0) return null;
  final segment = location.path.substring(at + marker.length).split("/").first;
  return Uri.decodeComponent(segment);
}

/// [repo]'s newest release tag, read off the redirect its `releases/latest`
/// page answers with — no API call, no rate limit, and the tag in the one
/// header GitHub has always put there.
Future<String> latestReleaseTag(
  http.Client client,
  String repo, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final request = http.Request("GET", latestReleaseUrl(repo))
    ..followRedirects = false
    ..maxRedirects = 0;
  final response = await client.send(request).timeout(timeout);
  try {
    if (response.statusCode >= 400) {
      throw http.ClientException(
        "${response.statusCode} for the latest release of $repo",
        request.url,
      );
    }
    final location = response.headers["location"];
    final tag = location == null ? null : latestTagOf(Uri.parse(location));
    if (tag == null) {
      throw FormatException(
        "the latest release of $repo points at $location, which names no "
        "tag",
      );
    }
    return tag;
  } finally {
    // A redirect's body is nothing, but a body nobody reads holds the
    // socket until the client is closed. A body that errors while it is
    // drained says nothing about the tag, which is already in hand.
    try {
      await response.stream.drain<void>();
    } catch (_) {}
  }
}

/// Where a check is, for the indicator that follows it.
enum UpdateStage { downloading, done, failed }

/// What a check is doing. [progress] is the download's fraction where the
/// release declared a length, null while it is unknown; [received] and
/// [total] are the bytes that fraction counts, for the label beside the bar.
class UpdateStatus {
  const UpdateStatus(
    this.stage, {
    this.progress,
    this.received = 0,
    this.total,
  });

  final UpdateStage stage;
  final double? progress;
  final int received;
  final int? total;

  @override
  bool operator ==(Object other) =>
      other is UpdateStatus &&
      other.stage == stage &&
      other.progress == progress &&
      other.received == received &&
      other.total == total;

  @override
  int get hashCode => Object.hash(stage, progress, received, total);
}

/// How many whole megabytes [bytes] is, the unit a release is cut in. Cut
/// down rather than rounded up, so what it says has arrived has: a label
/// beside a bar at 99% never reads `180MB/180MB`. Apart from `formatSize`,
/// which words a size for the explorer and keeps the unit's space: a label
/// beside a bar is compact, and it is the download that steps in these
/// megabytes, not the formatter.
int updateMegabytes(int bytes) => bytes >> 20;

/// How many whole percent [received] is of [total]; the same step the
/// download reports in.
int updatePercent(int received, int total) =>
    (received * 100 ~/ total).clamp(0, 100);

/// The label beside the progress bar: what has arrived against the size the
/// release declared, and how far along that is — `6MB/180MB (3%)`. Null where
/// nothing is known to have arrived yet, and the received size alone where
/// the release declared none.
String? updateProgressLabel(UpdateStatus status) {
  final total = status.total;
  final arrived = "${updateMegabytes(status.received)}MB";
  if (total == null || total <= 0) {
    return status.received > 0 ? arrived : null;
  }
  return "$arrived/${updateMegabytes(total)}MB "
      "(${updatePercent(status.received, total)}%)";
}

/// What a check the user asked for by hand came to, so the page that asked
/// can say what the indicator does not.
enum UpdateOutcome {
  /// A newer release is in place; the indicator says so.
  updated,

  /// The running build is the newest release there is.
  upToDate,

  /// Nothing was checked: a debug build, one the updater does not replace,
  /// a wake session, or a version nobody knows.
  unavailable,

  /// The tag, the download or the swap failed; the reason is in the log.
  failed,
}

/// The platform half of the automatic update — see "Putting the update in
/// place" in `packages/entoli_app/lib/core/platform/AGENTS.md`. One side per
/// desktop; the phones answer [UnavailableAppUpdateHost].
abstract class AppUpdateHost {
  /// Whether this build is one the updater serves at all. The three desktops
  /// are; it is what takes the setting's row off the page everywhere else.
  bool get available;

  /// The whole startup check: the setting's answer and the running build's
  /// version in, nothing out but the log and [onStatus]. Never throws — a
  /// network that is not there is the ordinary shape of a laptop waking up,
  /// and startup carried on while this ran.
  Future<void> check({
    required String? version,
    required bool enabled,
    void Function(UpdateStatus status)? onStatus,
  });

  /// The check the user pressed Check Now for: the same one whatever the
  /// setting says, answered with what came of it. Never throws, like [check].
  Future<UpdateOutcome> checkNow({
    required String? version,
    void Function(UpdateStatus status)? onStatus,
  });
}

/// The answer on the platforms that do not update themselves: Android and
/// iOS, which reach releases through their own channels. Every
/// question is answered honestly and nothing runs.
class UnavailableAppUpdateHost implements AppUpdateHost {
  const UnavailableAppUpdateHost();

  @override
  bool get available => false;

  @override
  Future<void> check({
    required String? version,
    required bool enabled,
    void Function(UpdateStatus status)? onStatus,
  }) async {}

  @override
  Future<UpdateOutcome> checkNow({
    required String? version,
    void Function(UpdateStatus status)? onStatus,
  }) async => UpdateOutcome.unavailable;
}
