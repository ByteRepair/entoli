import "dart:typed_data";

import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/link_bytes.dart" show appLinkMaxLength;

import "../core/l10n/phrases.dart";
import "share_choices.dart";

/// What a share dialog's footer says, and whether it is a problem.
typedef ShareStatus = ({String text, bool alarming});

/// Where a share goes, one per tab of the share dialog: what the tab says,
/// what of the ticks it leaves out, and what Share makes of them. The ticks
/// themselves are [ShareChoices], one for both tabs.
enum ShareTarget {
  /// A link anyone can open in the viewer, up to [appLinkMaxLength] long.
  link(ModelsPhrase.link, exact: false),

  /// An `.entoli_chat` file, which has no length to keep under.
  file(ShellPhrase.file, exact: true);

  const ShareTarget(this.tab, {required this.exact});

  final Phrase tab;

  /// Whether it needs every size measured whole.
  final bool exact;

  /// The line over the list.
  String intro(Translation tr) => switch (this) {
    link => tr(ChatPhrase.shareGoesToAnyoneWithLink),
    file => tr(ChatPhrase.shareGoesToAnyoneWithFile),
  };

  ShareStatus status(ShareChoices choices, Translation tr) => switch (this) {
    link => switch (choices.linkFit) {
      null => (text: tr(ChatPhrase.measuringTheLink), alarming: false),
      final fit when !fit.fits => (
        text: tr(ChatPhrase.tooLongToShareAs, {
          "size": formatSize(fit.length),
          "max": formatSize(appLinkMaxLength),
        }),
        alarming: true,
      ),
      ShareFit(:final dropped) when dropped.isNotEmpty => (
        text: tr(ChatPhrase.tooLongForALink),
        alarming: true,
      ),
      final fit => (
        text: tr(ChatPhrase.sizeOfMaxOfLink, {
          "size": formatSize(fit.length),
          "max": formatSize(appLinkMaxLength),
        }),
        alarming: false,
      ),
    },
    file => switch (choices.zipSize) {
      null => (text: tr(ChatPhrase.measuringTheFile), alarming: false),
      final size => (
        text: tr(ChatPhrase.sizeInAll, {"size": formatSize(size)}),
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
