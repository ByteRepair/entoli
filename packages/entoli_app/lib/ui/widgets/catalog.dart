import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/installable.dart" show ModelFacts;
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/view/translation.dart";

import "../../core/l10n/translation.dart";
import "enabled_rows.dart";
import "resettable_field.dart";

// The voice models and the Linux the agent runs commands in are different
// enough to be two catalogs and identical in all of this.

/// The three-line height follows from whether any optional line is there rather
/// than being decided at each call site.
class CatalogTile extends StatelessWidget {
  const CatalogTile({
    super.key,
    required this.title,
    required this.trailing,
    this.summary,
    this.note,
    this.tags = const [],
    this.failure,
    this.progress,
  });

  /// A widget rather than a string, since a row may carry a badge beside its
  /// name.
  final Widget title;

  final String? summary;

  final String? note;

  final List<Widget> tags;

  final String? failure;

  final DownloadProgress? progress;

  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return ListTile(
      isThreeLine:
          note != null ||
          tags.isNotEmpty ||
          failure != null ||
          progress != null,
      title: title,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary != null) Text(summary!),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 4, children: tags),
          ],
          if (note != null)
            Text(
              note!,
              style: small?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          if (failure != null)
            Text(
              failure!,
              style: small?.copyWith(color: theme.colorScheme.error),
            ),
          if (progress != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress!.bar),
            const SizedBox(height: 4),
            Text(
              progress!.unpacking
                  ? context.tr.models.unpacking
                  : progress!.total > 0
                  ? context.tr.models.receivedOfTotal(
                      received: formatSize(progress!.received),
                      total: formatSize(progress!.total),
                    )
                  : context.tr.models.downloading,
              style: small,
            ),
          ],
        ],
      ),
      trailing: trailing,
    );
  }
}

/// The one button a row gets: download, cancel, or delete, and **never more
/// than one at a time** — the one exception is [onUpdate], which draws Update
/// beside Delete.
class CatalogAction extends StatelessWidget {
  const CatalogAction({
    super.key,
    required this.downloading,
    required this.installed,
    required this.onCancel,
    required this.onDelete,
    required this.deleteTitle,
    required this.deleteMessage,
    this.onDownload,
    this.onUpdate,
  });

  final bool downloading;
  final bool installed;
  final VoidCallback onCancel;
  final VoidCallback onDelete;
  final String deleteTitle;
  final String deleteMessage;
  final VoidCallback? onDownload;
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    if (downloading) {
      return IconButton(
        icon: const Icon(Icons.close),
        tooltip: context.tr.common.cancel,
        onPressed: onCancel,
      );
    }
    if (installed) {
      final delete = IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: context.tr.common.delete,
        onPressed: () => _confirmDelete(context),
      );
      final update = onUpdate;
      if (update == null) return delete;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.update),
            tooltip: context.tr.common.update,
            onPressed: update,
          ),
          delete,
        ],
      );
    }
    return IconButton(
      icon: const Icon(Icons.download_outlined),
      tooltip: context.tr.common.download,
      onPressed: onDownload,
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await confirm(
      context,
      title: deleteTitle,
      message: deleteMessage,
      confirmLabel: context.tr.common.delete,
      destructive: true,
    );
    if (ok) onDelete();
  }
}

/// A field over what is installed, and **not** over the catalog: a picker
/// offering something to download first fails when it is used.
///
/// Not [ResettableDropdown], which looks the same and means something else —
/// there null is "inherit whatever the level above says" and comes with a reset
/// button. Here it is either a choice of its own ([none], as Android is for the
/// terminal) or nothing picked yet, and neither has a level above it.
class InstalledPicker extends StatelessWidget {
  const InstalledPicker({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onPick,
    this.none,
    this.description,
  });

  final String label;

  final String? description;

  /// Id to name, in the order they should be offered.
  final Map<String, String> options;

  final String? value;
  final ValueChanged<String?> onPick;

  /// What the null entry reads as, where null is an answer rather than an
  /// absence; null leaves it a hint instead.
  final String? none;

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty && none == null) {
      return LabelledField(
        label: label,
        child: Text(
          context.tr.models.nothingDownloadedYet,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }
    return LabelledField(
      label: label,
      child: DropdownButtonFormField<String?>(
        isExpanded: true,
        decoration: InputDecoration(helperText: description),
        // A setting naming something since deleted is a value no item carries,
        // which `DropdownButton` asserts on.
        initialValue: options.containsKey(value) ? value : null,
        hint: Text(context.tr.common.none),
        items: [
          if (none != null)
            DropdownMenuItem<String?>(value: null, child: Text(none!)),
          for (final entry in options.entries)
            DropdownMenuItem<String?>(
              value: entry.key,
              child: Text(entry.value),
            ),
        ],
        onChanged: EnabledRows.of(context) ? onPick : null,
      ),
    );
  }
}

/// A model's facts as tags, as many as are known, in one order for every
/// catalog.
List<Widget> modelTags(ModelFacts facts, Translations tr) => [
  if (facts.parameters case final p?)
    InfoTag(Icons.memory, tr.models.nParams(n: p)),
  if (facts.languages case final l?) InfoTag(Icons.translate, l.said(tr)),
  if (facts.bytes case final b?)
    InfoTag(Icons.download_outlined, formatSize(b)),
  if (facts.quantisation case final q?) InfoTag(Icons.compress, q),
  if (facts.context case final n?)
    InfoTag(Icons.data_usage, tr.models.nContext(n: tokenCount(n))),
  if (facts.voices case final v?)
    InfoTag(Icons.record_voice_over_outlined, tr.models.nVoices(n: v)),
  if (facts.licence case final l?) InfoTag(Icons.gavel_outlined, l),
];

enum InfoTone { plain, good, warn }

class InfoTag extends StatelessWidget {
  const InfoTag(this.icon, this.label, {super.key, this.tone = InfoTone.plain});

  final IconData icon;
  final String label;
  final InfoTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (bg, fg) = switch (tone) {
      InfoTone.plain => (colors.surfaceContainerHigh, colors.onSurfaceVariant),
      InfoTone.good => (colors.primaryContainer, colors.onPrimaryContainer),
      InfoTone.warn => (colors.errorContainer, colors.onErrorContainer),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        // Not a full pill: on a narrow screen the label wraps to two lines.
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tone == InfoTone.plain ? null : fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
