import "package:collection/collection.dart";
import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/turn_driver.dart";

import "../approvals.dart";
import "../turn_surface.dart";
import "voice_dialogue.dart";

/// Something the work waits on the user for, as a voice puts it to them: what
/// it asks, the answers it takes, and what each of them does.
abstract class VoicePrompt {
  const VoicePrompt();

  /// Everything the chat [stage] speaks into waits on, in the order it is
  /// asked.
  static List<VoicePrompt> waitingIn(VoiceStage stage) {
    final view = stage.view;
    final driver = stage.driver;
    if (view == null || driver == null) return const [];
    final surface = TurnSurfaceModel(view);
    return [
      for (final approval in surface.approvals)
        PermissionPrompt(driver, approval, approvalAnswers(driver, approval)),
      if (surface.asked case final request?) QuestionPrompt(driver, request),
    ];
  }

  /// The approval's or the request's.
  String get id;

  String get asks;

  /// What each answer is called.
  List<String> get answers;

  /// What choosing [answer] comes to, [heard] being the user's own words.
  /// Null where it is none of [answers].
  PromptStep? choose(String answer, {required String heard});
}

/// What answering a [VoicePrompt] comes to.
sealed class PromptStep {
  const PromptStep(this.told);

  /// What the voice is told of it.
  final String told;
}

/// The prompt has more to ask.
final class AsksMore extends PromptStep {
  const AsksMore(super.told, this.next);
  final VoicePrompt next;
}

/// The prompt has its answer, which [give] hands what waits.
final class Settled extends PromptStep {
  const Settled(super.told, this.give);
  final Future<void> Function() give;
}

/// A call waiting to be allowed, with the answers its banner offers.
final class PermissionPrompt extends VoicePrompt {
  PermissionPrompt(this._driver, this._approval, this._offered);

  final TurnDriver _driver;
  final ToolApproval _approval;
  final Set<ApprovalResponse> _offered;

  static String _nameOf(ApprovalResponse response) => switch (response) {
    ApprovalResponse.allow => "allow",
    ApprovalResponse.deny => "deny",
    ApprovalResponse.alwaysAllowChat => "always allow in this chat",
    ApprovalResponse.alwaysAllowProject => "always allow in this project",
  };

  @override
  String get id => _approval.id;

  @override
  String get asks => livePermission(
    _approval,
    standing: _offered.contains(ApprovalResponse.alwaysAllowChat),
  );

  @override
  List<String> get answers => [..._offered.map(_nameOf)];

  @override
  PromptStep? choose(String answer, {required String heard}) {
    final named = answer.trim().toLowerCase();
    final response = _offered.firstWhereOrNull((r) => _nameOf(r) == named);
    if (response == null) return null;
    return Settled(
      response.isAllow ? livePromptAllowed : livePromptDenied,
      () => _driver.answer(_approval, response),
    );
  }
}

/// One question of a request, asked after those [_answered]. The turn is
/// given the answers once the last has its own.
final class QuestionPrompt extends VoicePrompt {
  const QuestionPrompt(
    this._driver,
    this._request, [
    this._answered = const [],
  ]);

  final TurnDriver _driver;
  final AskRequest _request;
  final List<String?> _answered;

  AskQuestion get _question => _request.questions[_answered.length];

  @override
  String get id => _request.id;

  @override
  String get asks => liveQuestion(
    _question,
    at: _answered.length + 1,
    total: _request.questions.length,
  );

  @override
  List<String> get answers => [
    for (final option in _question.options) option.label,
    liveOwnWords,
    liveSkip,
  ];

  @override
  PromptStep? choose(String answer, {required String heard}) {
    final named = answer.trim().toLowerCase();
    final option = _question.options.firstWhereOrNull(
      (option) => option.label.toLowerCase() == named,
    );
    if (option != null) return _answer(option.answer);
    return switch (named) {
      // Never the voice's wording of them.
      liveOwnWords => _answer(heard),
      liveSkip => _answer(null),
      _ => null,
    };
  }

  PromptStep _answer(String? answer) {
    final answers = [..._answered, answer];
    return answers.length < _request.questions.length
        ? AsksMore(
            liveQuestionAnswered,
            QuestionPrompt(_driver, _request, answers),
          )
        : Settled(
            liveQuestionAnswered,
            () => _driver.answerQuestions(id, answers),
          );
  }
}
