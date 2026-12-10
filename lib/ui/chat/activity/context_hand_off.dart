import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
import "package:path/path.dart" as p;

import "package:entoli_core/model/agent_browser.dart"
    show AgentBrowser, BrowserTab;
import "package:entoli_core/view/chat/activity/page_hand_off.dart";
import "package:entoli_core/view/widgets/text_file_page.dart" show openTextFile;
import "package:entoli_core/model/models.dart" show IntegrationRequestPart;
import "package:entoli_core/view/translation.dart";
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

  /// On a page of its own in the document editor: a message is often long,
  /// and the `/` and `@` it was written with complete here the way they did
  /// there.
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
      saveLabel: Phrase((tr) => tr.common.send),
    );
  }
}
