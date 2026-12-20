import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/llm/hosted_models.dart" show HostedChatModel;
import "package:entoli_core/agent/permission_classifier.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/permission.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../settings/model_roles.dart" show classifierSlot;
import "../voice/voice_models.dart" show runnableModels;

/// Whether the chat's classifier lets [request] run. Whatever else it says is
/// the user's to answer.
Future<bool> classifierAllows(
  Ref ref,
  CephalonRequest request,
  ClassifierRequest? asked,
) async {
  final model = runnableModels(ref)<HostedChatModel>(classifierSlot);
  if (model == null) return false;
  final verdict =
      await LlmClassifier(
        client: model.client,
        model: model.ref.modelId,
        context: model.info.context,
      ).classify(
        "desktop",
        jsonEncode({"action": request.command, "on": request.on}),
        workspace: "none",
        request: asked,
      );
  return verdict == ClassifierVerdict.allow;
}

/// The one action waiting on the user's answer, if any.
class CephalonApprovalGate {
  CephalonApprovalGate({required this.onAsked, required this.onAnswered});

  final void Function(CephalonRequest request) onAsked;
  final void Function() onAnswered;

  Completer<bool>? _pending;

  /// Answers the waiting action with [allow], if there is one.
  void _settle(bool allow) {
    final asked = _pending;
    _pending = null;
    asked?.complete(allow);
  }

  /// Asks the user, answering false the one that was waiting.
  Future<bool> ask(CephalonRequest request) {
    _settle(false);
    final asked = _pending = Completer<bool>();
    onAsked(request);
    return asked.future;
  }

  /// The user's answer to the action waiting, if any.
  void answer(bool allow) {
    _settle(allow);
    onAnswered();
  }

  /// No longer waiting on the user: the action is answered no.
  void cancel() => _settle(false);
}
