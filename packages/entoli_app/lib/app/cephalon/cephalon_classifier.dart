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
