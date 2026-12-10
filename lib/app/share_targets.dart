import "dart:typed_data";

import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/link_bytes.dart" show appLinkMaxLength;

import "../core/l10n/translation.dart";
import "share_choices.dart";

/// What a share dialog's footer says, and whether it is a problem.
typedef ShareStatus = ({String text, bool alarming});

/// Where a share goes, one per tab of the share dialog: what the tab says,
/// what of the ticks it leaves out, and what Share makes of them. The ticks
/// themselves are [ShareChoices], one for both tabs.
enum ShareTarget {
  /// A link anyone can open in the viewer, up to [appLinkMaxLength] long.
  link(exact: false),

  /// An `.entoli_chat` file, which has no length to keep under.
  file(exact: true);

  const ShareTarget({required this.exact});

  Phrase get tab => Phrase(
    (tr) => switch (this) {
      ShareTarget.link => tr.models.link,
      ShareTarget.file => tr.shell.file,
    },
  );

  /// Whether it needs every size measured whole.
  final bool exact;

  /// The line over the list.
  String intro(Translations tr) => switch (this) {
    link => tr.chat.shareGoesToAnyoneWithLink,
    file => tr.chat.shareGoesToAnyoneWithFile,
  };

  ShareStatus status(ShareChoices choices, Translations tr) => switch (this) {
    link => switch (choices.linkFit) {
      null => (text: tr.chat.measuringTheLink, alarming: false),
      final fit when !fit.fits => (
        text: tr.chat.tooLongToShareAs(
          max: formatSize(appLinkMaxLength),
          size: formatSize(fit.length),
        ),
        alarming: true,
      ),
      ShareFit(:final dropped) when dropped.isNotEmpty => (
        text: tr.chat.tooLongForALink,
        alarming: true,
      ),
      final fit => (
        text: tr.chat.sizeOfMaxOfLink(
          max: formatSize(appLinkMaxLength),
          size: formatSize(fit.length),
        ),
        alarming: false,
      ),
    },
    file => switch (choices.zipSize) {
      null => (text: tr.chat.measuringTheFile, alarming: false),
      final size => (
        text: tr.chat.sizeInAll(size: formatSize(size)),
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
