import "package:entoli_core/transcript/handoff.dart";
import "package:entoli_core/model/models.dart" show IntegrationRequestPart;
import "package:entoli_core/model/agent_browser.dart"
    show AgentBrowser, BrowserTab;
import "package:entoli_core/view/chat/activity/page_hand_off.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/notice.dart";
import "package:entoli_core/view/widgets/text_file_page.dart";
import "package:path/path.dart" as p;

import "translation.dart";

/// Details, files, artifacts and the plan open here read only; a skill or the
/// agent's browser says to open the chat in Entoli.
class SharedChatHandOff extends PageHandOff {
  const SharedChatHandOff(super.context);

  @override
  Future<void> openFile(String path) async {
    final download = await openTextFile(
      context,
      path,
      p.basename(path),
      readOnly: true,
      popsBinary: true,
    );
    if (download == true) {
      await attempt(() => container.read(fileHandoffProvider).open(path));
    }
  }

  @override
  Future<void> installSkill(String chatId, String installId) async =>
      _inApp(context.tr.viewer.aSkillOpensInEntoli);

  @override
  Future<void> enableIntegration(
    String chatId,
    IntegrationRequestPart request,
  ) async => _inApp(context.tr.viewer.anIntegrationOpensInEntoli);

  @override
  Future<void> openBrowser(AgentBrowser browser, BrowserTab tab) async =>
      _inApp(context.tr.viewer.theAgentsBrowserOpensIn);

  /// Never asked: a shared chat has no driver, so nothing in it is editable.
  @override
  Future<String?> editMessage(String text) async => null;

  /// Never asked: a shared chat has no room to compact again.
  @override
  Future<void> retryCompaction(String chatId) async {}

  void _inApp(String message) {
    if (context.mounted) notify(context, message);
  }
}
