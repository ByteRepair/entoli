import "dart:convert";

import "../../model/log.dart";
import "../../model/permission.dart";

/// The tool name the classifier judges a reply's actions under.
const desktopToolName = "desktop";

/// The check a reply's actions wait on before any of them runs.
abstract interface class DeskSafety {
  /// [actions], one a line: each command and what it acts on.
  Future<SafetyCheck> check(List<String> actions);
}

enum SafetyOutcome { allowed, blocked, cancelled, unavailable }

class SafetyCheck {
  const SafetyCheck(this.outcome, [this.explanation = ""]);

  final SafetyOutcome outcome;
  final String explanation;

  /// Whether the actions may run: no check is no refusal.
  bool get passes =>
      outcome == SafetyOutcome.allowed || outcome == SafetyOutcome.unavailable;
}

/// The check as the app's permission classifier makes it, judged against
/// what the user said in the chat.
class ClassifierSafety implements DeskSafety {
  ClassifierSafety(this._classifier, this._request);

  /// Null where no classifier model is picked.
  final PermissionClassifier? _classifier;

  /// What the user asked for, as the chat has it now.
  final ClassifierRequest? Function() _request;

  @override
  Future<SafetyCheck> check(List<String> actions) async {
    final classifier = _classifier;
    if (classifier == null) return const SafetyCheck(SafetyOutcome.unavailable);
    try {
      final verdict = await classifier.classify(
        desktopToolName,
        jsonEncode({"action": actions.join("\n")}),
        workspace: "none: these act on the user's desktop",
        request: _request(),
      );
      return switch (verdict) {
        ClassifierVerdict.allow ||
        ClassifierVerdict.sandbox => const SafetyCheck(SafetyOutcome.allowed),
        ClassifierVerdict.ask => const SafetyCheck(
          SafetyOutcome.blocked,
          "the user has not asked for this: ask them aloud, and do it again "
          "once they agree",
        ),
        ClassifierVerdict.deny => const SafetyCheck(
          SafetyOutcome.blocked,
          "this must never be done",
        ),
      };
    } catch (e) {
      logFailure("cephalon", "the safety check failed", e.runtimeType);
      return const SafetyCheck(SafetyOutcome.unavailable);
    }
  }
}
