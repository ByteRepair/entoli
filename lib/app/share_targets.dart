import "dart:typed_data";

import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/link_bytes.dart" show appLinkMaxLength;

import "share_choices.dart";

/// What a share dialog's footer says, and whether it is a problem.
typedef ShareStatus = ({String text, bool alarming});

/// Where a share goes, one per tab of the share dialog: what the tab says,
/// what of the ticks it leaves out, and what Share makes of them. The ticks
/// themselves are [ShareChoices], one for both tabs.
enum ShareTarget {
  /// A link anyone can open in the viewer, up to [appLinkMaxLength] long.
  link("Link", exact: false),

  /// An `.entoli_chat` file, which has no length to keep under.
  file("File", exact: true);

  const ShareTarget(this.tab, {required this.exact});

  final String tab;

  /// Whether it needs every size measured whole.
  final bool exact;

  /// The line over the list.
  String intro(Translation tr) => switch (this) {
    link => tr(
      "The conversation and its sub-agents always go. "
      "Anyone with the link can read all of it.",
    ),
    file => tr(
      "The conversation and its sub-agents always go. "
      "Anyone with the file can read all of it.",
    ),
  };

  ShareStatus status(ShareChoices choices, Translation tr) => switch (this) {
    link => switch (choices.linkFit) {
      null => (text: tr("Measuring the link…"), alarming: false),
      final fit when !fit.fits => (
        text: tr(
          "Too long to share as a link, even with no files: {size} of {max}.",
          {"size": formatSize(fit.length), "max": formatSize(appLinkMaxLength)},
        ),
        alarming: true,
      ),
      ShareFit(:final dropped) when dropped.isNotEmpty => (
        text: tr(
          "Too long for a link: what is in red is left out. Untick "
          "something to keep the rest.",
        ),
        alarming: true,
      ),
      final fit => (
        text: tr("{size} of {max} of link.", {
          "size": formatSize(fit.length),
          "max": formatSize(appLinkMaxLength),
        }),
        alarming: false,
      ),
    },
    file => switch (choices.zipSize) {
      null => (text: tr("Measuring the file…"), alarming: false),
      final size => (
        text: tr("{size} in all.", {"size": formatSize(size)}),
        alarming: false,
      ),
    },
  };

  /// The sections ticked but not going, drawn in red.
  Set<ShareSection> leftOut(ShareChoices choices) => switch (this) {
    link => choices.linkFit?.dropped ?? const {},
    file => const {},
  };

  bool ready(ShareChoices choices) => switch (this) {
    link => choices.linkFit?.fits ?? false,
    file => choices.zipSize != null,
  };

  /// What Share hands on, or null where the files changed under the measure.
  Future<ShareResult?> make(ShareChoices choices) async => switch (this) {
    link => switch (await choices.link()) {
      final link? => SharedLink(link),
      null => null,
    },
    file => SharedFile(chatFileName(choices.chat.title), await choices.zip()),
  };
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
