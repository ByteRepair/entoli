import "package:collection/collection.dart";
import "package:entoli_core/agent/integrations/catalog.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/integration_request.dart";
import "package:entoli_core/model/models.dart"
    show IntegrationAnswer, IntegrationRequestPart;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/chat_controller.dart";
import "../../app/settings/integrations.dart";
import "../../core/l10n/translation.dart";
import "../../app/devices/chat.dart";
import "../../providers.dart";
import "integration_settings_dialog.dart";

/// The requests whose dialog is open or whose answer is on its way, so a
/// second tap on the card does nothing.
final _answering = <String>{};

/// Answers an agent's [request] to switch an integration on: the app's own
/// words first, then the agent's reason, quoted as its own so it cannot
/// pass for the app's. A dialog closed without a choice answers nothing,
/// and the card stays to tap again. An answered card opens nothing; the
/// check here covers an answer that landed while the dialog was open.
Future<void> answerIntegrationRequest(
  BuildContext context,
  String chatId,
  IntegrationRequestPart request,
) async {
  if (!_answering.add(request.requestId)) return;
  try {
    await guarded(context, () => _answer(context, chatId, request));
  } finally {
    _answering.remove(request.requestId);
  }
}

Future<void> _answer(
  BuildContext context,
  String chatId,
  IntegrationRequestPart request,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final label = integrationLabel(request).said(context.tr);
  final chat = container.read(deviceChatProvider(chatId)).controller;
  if (chat == null) {
    return tell(
      context,
      title: context.tr.devices.answerOnTheChatsDevice,
      message: context.tr.devices.labelWouldBeSwitchedOn(label: label),
    );
  }
  final messages = container
      .read(chatControllerProvider(chatId))
      .chat
      ?.messages;
  if (integrationAnswered(messages ?? const [], request.requestId)) {
    return tell(
      context,
      title: context.tr.devices.alreadyAnswered,
      message: context.tr.devices.thisRequestForLabelHas(label: label),
    );
  }
  final state = (await container.read(deviceIntegrationsProvider).states())
      .firstWhereOrNull((s) => s.integration.kind.id == request.integration);
  if (!context.mounted) return;
  if (state == null) {
    return tell(
      context,
      title: context.tr.devices.noLabelHere(label: label),
      message: context.tr.devices.thisDeviceHasNoLabel(label: label),
    );
  }
  final integration = state.integration;
  if (!state.switchable) {
    if (state.live) {
      return tell(
        context,
        title: context.tr.devices.labelIsOn(label: label),
        message: context.tr.devices.labelIsAlreadySwitchedOn(label: label),
      );
    }
    return explainRefusal(context, SwitchAnswer(integration, state.access));
  }
  final allowed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.tr.devices.switchOnLabel(label: label)),
      content: Text(
        context.tr.devices.theAgentIsAskingTo(
          description: integration.description.said(context.tr),
          label: label,
          reason: request.reason,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.tr.common.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.tr.common.allow),
        ),
      ],
    ),
  );
  if (allowed == null) return;
  final answer = allowed && context.mounted
      ? await switchOnWithSetup(context, integration)
      : null;
  await chat.answerIntegration(request.requestId, switch (answer?.access) {
    null => IntegrationAnswer.cancelled,
    IntegrationAccess.granted => IntegrationAnswer.allowed,
    // The system's own prompt, dismissed, or one only its settings give.
    IntegrationAccess.notAsked ||
    IntegrationAccess.inSettings ||
    IntegrationAccess.unset => IntegrationAnswer.cancelled,
    IntegrationAccess.denied ||
    IntegrationAccess.restricted => IntegrationAnswer.refused,
  });
  if (answer != null && context.mounted) {
    await explainRefusal(context, answer);
  }
}

/// Switches [integration] on, and every integration above it, opening the
/// settings of the first that has its fields to fill in before it can be.
/// A form closed without saving leaves it off.
Future<SwitchAnswer> switchOnWithSetup(
  BuildContext context,
  Integration integration,
) async {
  final switches = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(integrationSwitchesProvider);
  var answer = await switches.switchOn(integration);
  while (answer.access == IntegrationAccess.unset) {
    if (!context.mounted) break;
    if (!await editIntegrationSettings(context, answer.integration)) break;
    answer = await switches.switchOn(integration);
  }
  return answer;
}

/// What to do about a refusal the system will not ask about again, or a
/// permission only its settings give; nothing for any other answer. The
/// integration named is the one that answered, which may be a parent that
/// had to be switched on first.
Future<void> explainRefusal(BuildContext context, SwitchAnswer answer) async {
  final integration = answer.integration;
  final label = integration.kind.label.said(context.tr);
  switch (answer.access) {
    case IntegrationAccess.granted:
    case IntegrationAccess.notAsked:
    case IntegrationAccess.unset:
      return;
    case IntegrationAccess.inSettings:
      final open = await confirm(
        context,
        title: context.tr.devices.allowLabelInSettings(label: label),
        message: context.tr.devices.labelIsGivenToEntoli(label: label),
        confirmLabel: context.tr.devices.openSettings,
      );
      if (open) await integration.openSystemSettings();
    case IntegrationAccess.denied:
      final open = await confirm(
        context,
        title: context.tr.devices.labelIsOffForEntoli(label: label),
        message: context.tr.devices.theSystemWillNotAsk(label: label),
        confirmLabel: context.tr.devices.openSettings,
      );
      if (open) await integration.openSystemSettings();
    case IntegrationAccess.restricted:
      await tell(
        context,
        title: context.tr.devices.labelIsRestricted(label: label),
        message: context.tr.devices.thisDeviceDoesNotLet(label: label),
      );
  }
}
