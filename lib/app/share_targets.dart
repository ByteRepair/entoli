import "dart:typed_data";

import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/model/link_bytes.dart" show appLinkMaxLength;

import "share_choices.dart";

/// What a share dialog's footer says, and whether it is a problem.
typedef ShareStatus = ({String text, bool alarming});

/// Where a share goes, one per tab of the share dialog: what the tab says,
/// what of the ticks it leaves out, and what Share makes of them. The ticks
/// themselves are [ShareChoices], one for both tabs.
sealed class ShareTarget {
  const ShareTarget();

  static const all = [LinkTarget(), FileTarget()];

  String get tab;

  /// The line over the list.
  String get intro;

  /// Whether it needs every size measured whole.
  bool get exact;

  ShareStatus status(ShareChoices choices);

  /// The sections ticked but not going, drawn in red.
  Set<ShareSection> leftOut(ShareChoices choices) => const {};

  bool ready(ShareChoices choices);

  /// What Share hands on, or null where the files changed under the measure.
  Future<ShareResult?> make(ShareChoices choices);
}

/// A link anyone can open in the viewer, up to [appLinkMaxLength] long.
final class LinkTarget extends ShareTarget {
  const LinkTarget();

  @override
  String get tab => "Link";

  @override
  String get intro =>
      "The conversation and its sub-agents always go. "
      "Anyone with the link can read all of it.";

  @override
  bool get exact => false;

  @override
  ShareStatus status(ShareChoices choices) {
    final fit = choices.linkFit;
    return switch (fit) {
      null => (text: "Measuring the link…", alarming: false),
      ShareFit(fits: false) => (
        text:
            "Too long to share as a link, even with no files: "
            "${formatSize(fit.length)} of ${formatSize(appLinkMaxLength)}.",
        alarming: true,
      ),
      ShareFit(:final dropped) when dropped.isNotEmpty => (
        text:
            "Too long for a link: what is in red is left out. Untick "
            "something to keep the rest.",
        alarming: true,
      ),
      _ => (
        text:
            "${formatSize(fit.length)} of ${formatSize(appLinkMaxLength)} "
            "of link.",
        alarming: false,
      ),
    };
  }

  @override
  Set<ShareSection> leftOut(ShareChoices choices) =>
      choices.linkFit?.dropped ?? const {};

  @override
  bool ready(ShareChoices choices) => choices.linkFit?.fits ?? false;

  @override
  Future<ShareResult?> make(ShareChoices choices) async {
    final link = await choices.link();
    return link == null ? null : SharedLink(link);
  }
}

/// An `.entoli_chat` file, which has no length to keep under.
final class FileTarget extends ShareTarget {
  const FileTarget();

  @override
  String get tab => "File";

  @override
  String get intro =>
      "The conversation and its sub-agents always go. "
      "Anyone with the file can read all of it.";

  @override
  bool get exact => true;

  @override
  ShareStatus status(ShareChoices choices) => switch (choices.zipSize) {
    null => (text: "Measuring the file…", alarming: false),
    final size => (text: "${formatSize(size)} in all.", alarming: false),
  };

  @override
  bool ready(ShareChoices choices) => choices.zipSize != null;

  @override
  Future<ShareResult?> make(ShareChoices choices) async =>
      SharedFile(chatFileName(choices.chat.title), await choices.zip());
}

/// What the share dialog closes with.
sealed class ShareResult {
  const ShareResult();
}

final class SharedLink extends ShareResult {
  const SharedLink(this.link);
  final String link;
}

final class SharedFile extends ShareResult {
  const SharedFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}
