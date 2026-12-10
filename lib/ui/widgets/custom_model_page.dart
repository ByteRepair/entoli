import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/transcript/reader.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/custom_model.dart";
import "../../app/model_role.dart";
import "../../core/l10n/translation.dart";

/// [draft] as a page: the model's facts, what it is, and what it can do.
/// Pops true once saved.
class CustomModelPage extends ConsumerStatefulWidget {
  const CustomModelPage(this.draft, {super.key});

  final CustomModelDraft draft;

  @override
  ConsumerState<CustomModelPage> createState() => _CustomModelPageState();
}

class _CustomModelPageState extends ConsumerState<CustomModelPage> {
  CustomModelDraft get _draft => widget.draft;
  var _saving = false;
  String? _failed;

  static final _caps = {
    ModelCap.toolCall: (
      Phrase((tr) => tr.models.toolCalling),
      Phrase((tr) => tr.models.requiredForAgenticUseWithout),
    ),
    ModelCap.reasoning: (Phrase((tr) => tr.models.reasoning), null),
    ModelCap.readsImages: (
      Phrase((tr) => tr.models.seesImages),
      Phrase((tr) => tr.models.imagesAreSentToIt),
    ),
    ModelCap.readsPdfs: (
      Phrase((tr) => tr.models.readsPDFs),
      Phrase((tr) => tr.models.pDFsAreSentToIt),
    ),
    ModelCap.makesImages: (Phrase((tr) => tr.models.makesImages), null),
  };

  void _edit(void Function() change) => setState(() {
    change();
    _failed = null;
  });

  Future<void> _save() async {
    if (_saving || !_draft.ready) return;
    setState(() => _saving = true);
    try {
      await saveCustomModel(WidgetReader(ref), _draft);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _failed = "$e");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _text(
    String label,
    String value,
    void Function(String) set, {
    String? helper,
    String? error,
    bool focused = false,
  }) => TextFormField(
    initialValue: value,
    autofocus: focused,
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      errorText: error,
    ),
    onChanged: (text) => _edit(() => set(text)),
    onFieldSubmitted: (_) => unawaited(_save()),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = _draft;
    final error = TextStyle(color: theme.colorScheme.error);
    const gap = SizedBox(height: 12);
    return DiscardGuard(
      edited: () => d.edited,
      child: Scaffold(
        appBar: PageBar(
          title: d.isNew
              ? context.tr.models.addModel
              : context.tr.models.editModel,
          actions: [
            PageAction.text(
              label: context.tr.common.save,
              onPressed: d.ready && !_saving ? () => unawaited(_save()) : null,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              context.tr.models.forAModelModelsDev,
              style: theme.textTheme.bodyMedium,
            ),
            gap,
            DropdownButtonFormField<String>(
              initialValue: d.provider.isEmpty ? null : d.provider,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr.models.provider,
              ),
              items: [
                for (final (id, name) in d.providers)
                  DropdownMenuItem(value: id, child: Text(name)),
              ],
              onChanged: (id) {
                if (id != null) _edit(() => d.provider = id);
              },
            ),
            gap,
            _text(
              context.tr.models.modelId,
              d.id,
              (t) => d.id = t,
              helper: context.tr.models.exactlyAsTheProvidersApi,
              focused: d.isNew,
            ),
            gap,
            _text(
              context.tr.models.displayNameOptional,
              d.name,
              (t) => d.name = t,
            ),
            gap,
            _text(
              context.tr.models.contextWindow,
              d.context,
              (t) => d.context = t,
              helper: context.tr.models.tokens,
              error: CustomModelDraft.notNumber(d.context)?.said(context.tr),
            ),
            gap,
            _text(
              context.tr.models.maxOutput,
              d.output,
              (t) => d.output = t,
              helper: context.tr.models.tokens,
              error: CustomModelDraft.notNumber(d.output)?.said(context.tr),
            ),
            gap,
            _text(
              context.tr.models.inputPrice,
              d.inputCost,
              (t) => d.inputCost = t,
              helper: context.tr.models.perMillionTokens,
              error: CustomModelDraft.notNumber(
                d.inputCost,
                decimal: true,
              )?.said(context.tr),
            ),
            gap,
            _text(
              context.tr.models.outputPrice,
              d.outputCost,
              (t) => d.outputCost = t,
              helper: context.tr.models.perMillionTokens,
              error: CustomModelDraft.notNumber(
                d.outputCost,
                decimal: true,
              )?.said(context.tr),
            ),
            gap,
            Text(context.tr.models.itIs, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            SegmentedButton<ModelRole>(
              segments: [
                ButtonSegment(
                  value: ModelRole.text,
                  label: Text(context.tr.shell.chat),
                ),
                ButtonSegment(
                  value: ModelRole.transcription,
                  label: Text(context.tr.models.transcribes),
                ),
                ButtonSegment(
                  value: ModelRole.speech,
                  label: Text(context.tr.models.speaks),
                ),
              ],
              selected: {d.kind},
              onSelectionChanged: (picked) =>
                  _edit(() => d.kind = picked.first),
            ),
            gap,
            if (!d.chat)
              Text(
                d.kind == ModelRole.transcription
                    ? context.tr.models.calledAtAudioTranscriptionsFor
                    : context.tr.models.calledAtAudioSpeechFor,
                style: theme.textTheme.bodyMedium,
              )
            else ...[
              Text(
                context.tr.models.whatItCanDo,
                style: theme.textTheme.titleSmall,
              ),
              for (final MapEntry(key: cap, value: (label, help))
                  in _caps.entries)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(label.said(context.tr)),
                  subtitle: help == null ? null : Text(help.said(context.tr)),
                  value: d.caps.contains(cap),
                  onChanged: (on) => _edit(
                    () => d.caps = {
                      for (final c in d.caps)
                        if (c != cap) c,
                      if (on) cap,
                    },
                  ),
                ),
              if (!d.caps.contains(ModelCap.toolCall))
                Text(context.tr.models.withoutToolCallingItIs, style: error),
              if (d.role == ModelRole.image &&
                  !d.caps.contains(ModelCap.makesImages)) ...[
                gap,
                Text(context.tr.models.itWillNotBeOffered),
              ],
            ],
            if (_failed case final failed?) ...[
              const SizedBox(height: 16),
              Text(failed, style: error),
            ],
          ],
        ),
      ),
    );
  }
}
