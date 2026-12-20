import "package:flutter/material.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/view/translation.dart";

import "../../../core/l10n/translation.dart";
import "prompt_pager.dart";

/// What stands where the composer does while the agent is waiting on an answer.
/// One question at a time, its options there to be clicked, and a bar of
/// segments saying which of them this is and which have been answered.
///
/// Nothing is sent until the user says so. Picking the last option used to
/// submit the lot, which made the panel a form with no review: an answer given
/// two questions ago could not be revisited without the whole thing going off
/// the moment the last one was picked. The segments are the way back to any of
/// them, and [onAnswered] only ever runs from the button.
///
/// The composer is gone for as long as the panel is up, so that button is the
/// only way out: with nothing picked it reads `Skip` and answers nothing, which
/// is how a user who has nothing to say gets the turn moving again.
///
/// Every question ends in a field to type an answer of one's own, since the
/// composer is not there to say it in: options the model thought of are not
/// always the answer, and a plan's "not like this" is only useful with what
/// to change. Typing picks it; the text is the answer.
class QuestionPanel extends StatefulWidget {
  const QuestionPanel({
    super.key,
    required this.request,
    required this.onAnswered,
  });

  final AskRequest request;

  /// One answer per question, in the order they were asked, null for each one
  /// left unanswered.
  final ValueChanged<List<String?>> onAnswered;

  @override
  State<QuestionPanel> createState() => _QuestionPanelState();
}

class _QuestionPanelState extends State<QuestionPanel> {
  late final List<String?> _answers = widget.request.unanswered;
  late final List<TextEditingController> _typed = [
    for (final _ in _questions) TextEditingController(),
  ];
  int _at = 0;

  List<AskQuestion> get _questions => widget.request.questions;

  @override
  void dispose() {
    for (final controller in _typed) {
      controller.dispose();
    }
    super.dispose();
  }

  /// The answer at [at] is the typed one rather than an option's.
  bool _typedPicked(int at) =>
      _answers[at] != null &&
      _questions[at].options.every((o) => o.answer != _answers[at]);

  void _type(String text) =>
      setState(() => _answers[_at] = text.trim().isEmpty ? null : text.trim());

  /// The typed answer, picked again from what is already in the field.
  void _pickTyped() => _type(_typed[_at].text);

  /// Picking moves on, which is the fast path through a batch. It stops at the
  /// last question rather than submitting there.
  void _pick(AskOption option) => setState(() {
    _answers[_at] = option.answer;
    if (_at < _questions.length - 1) _at++;
  });

  void _goTo(int at) => setState(() => _at = at);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final question = _questions[_at].shown(context.tr);
    final answeredNothing = _answers.every((a) => a == null);
    final pager = PromptPager(
      pages: [
        for (final (i, question) in _questions.indexed)
          (name: question.question, answered: _answers[i] != null),
      ],
      at: _at,
      onGoTo: _goTo,
    );
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pager.several) ...[
              PromptIndicator(
                pager: pager,
                label: context.tr.chat.questionNOfTotal(
                  n: _at + 1,
                  total: _questions.length,
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text(question.question, style: theme.textTheme.titleMedium),
            if (question.summary != null) ...[
              const SizedBox(height: 4),
              Text(
                question.summary!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            // A long list of options must not push the conversation off screen,
            // so it scrolls inside the panel instead of growing it.
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final option in question.options)
                      _OptionTile(
                        option: option,
                        isPicked: _answers[_at] == option.answer,
                        onTap: () => _pick(option),
                      ),
                    _TypedTile(
                      // One field per question, so moving between them keeps
                      // what was typed into each.
                      key: ValueKey(_at),
                      controller: _typed[_at],
                      isPicked: _typedPicked(_at),
                      onChanged: _type,
                      onTap: _pickTyped,
                      onSubmitted: () {
                        if (_at < _questions.length - 1) _goTo(_at + 1);
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (pager.several) PromptArrows(pager),
                const Spacer(),
                // One button, because there is one action: send what has been
                // picked. Two names for it would be two promises, and only the
                // wording changes with what there is to send.
                FilledButton(
                  onPressed: () => widget.onAnswered(List.of(_answers)),
                  child: Text(
                    answeredNothing
                        ? context.tr.devices.skip
                        : context.tr.common.send,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.isPicked,
    required this.onTap,
  });

  final AskOption option;

  /// Answered already, and come back to.
  final bool isPicked;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: isPicked
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        option.label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (option.detail != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          option.detail!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // The tile's colour says this already, and says it in a hue a
                // reader who cannot separate it from the others is left with
                // nothing by.
                if (isPicked) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.check,
                    size: 18,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The last row of every question: an answer the user writes themselves.
class _TypedTile extends StatelessWidget {
  const _TypedTile({
    super.key,
    required this.controller,
    required this.isPicked,
    required this.onChanged,
    required this.onTap,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final bool isPicked;
  final ValueChanged<String> onChanged;
  final VoidCallback onTap;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A press anywhere on it re-picks what it holds. A listener rather than
    // the field's own onTap, which a focused field does not report for
    // every tap.
    return Listener(
      onPointerDown: (_) => onTap(),
      child: Material(
        color: isPicked
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  onChanged: onChanged,
                  onSubmitted: (_) => onSubmitted(),
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    hintText: context.tr.chat.somethingElseTypeYourOwn,
                    border: InputBorder.none,
                    isDense: true,
                  ),
                ),
              ),
              if (isPicked) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.check,
                  size: 18,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
