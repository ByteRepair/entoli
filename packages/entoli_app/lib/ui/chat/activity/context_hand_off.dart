import "dart:async";

import "package:path/path.dart" as p;

import "package:entoli_core/model/agent_browser.dart"
    show AgentBrowser, BrowserTab;
import "package:entoli_core/view/chat/activity/page_hand_off.dart";
import "package:entoli_core/view/widgets/text_file_page.dart"
    show EditorKind, openTextFile;
import "package:entoli_core/model/models.dart" show IntegrationRequestPart;
import "package:entoli_core/view/translation.dart";
import "../../../app/devices/chat.dart" show deviceChatProvider;
import "../../../core/l10n/translation.dart";
import "../../integrations/integration_dialogs.dart";
import "../../selection.dart" show selectedProjectProvider;
import "../../skills/skill_view.dart"
    show DraftedSkill, SkillViewPage, openSkillPage;
import "../../widgets/prompt_field.dart" show PromptEditor;
import "../widgets/browser_strip.dart" show openBrowserTab;

/// The app's hand-off: a page pushed over the context of what was tapped.
class ContextHandOff extends PageHandOff {
  const ContextHandOff(super.context);

  @override
  Future<void> openFile(String path) async =>
      unawaited(openTextFile(context, path, p.basename(path)));

  @override
  Future<void> installSkill(String chatId, String installId) => openSkillPage(
    context,
    SkillViewPage.install(DraftedSkill(chatId: chatId, installId: installId)),
  );

  @override
  Future<void> enableIntegration(
    String chatId,
    IntegrationRequestPart request,
  ) => answerIntegrationRequest(context, chatId, request);

  @override
  Future<void> openBrowser(AgentBrowser browser, BrowserTab tab) async =>
      openBrowserTab(context, browser, tab);

  @override
  Future<void> retryCompaction(String chatId) => attempt(() async {
    final hosted = container.read(deviceChatProvider(chatId)).hosted;
    if (hosted == null) return;
    await hosted.retryCompaction();
  });

  /// A message opens in the document editor on a page of its own, so its `/`
  /// and `@` complete there.
  @override
  Future<String?> editMessage(String text) {
    final at = container.read(selectedProjectProvider);
    return PromptEditor.open(
      context,
      title: context.tr.chat.editMessage,
      text: text,
      hint: context.tr.chat.message,
      project: at.project,
      device: at.device,
      kind: EditorKind.message,
    );
  }
}
