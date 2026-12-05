import "package:entoli_core/agent/integrations/compose.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/messages/message_history_integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";

import "apple_messages.g.dart";

/// Messages on iOS: the compose sheet, which hands the user a draft and
/// says how they closed it. iOS lets no app read or send texts itself.
class IosMessages extends MessagesIntegration implements DraftsMessages {
  final _api = AppleMessagesApi();

  /// A device that cannot text — an iPad without iMessage — has no sheet.
  @override
  Future<bool> available() => _api.available();

  @override
  Future<IntegrationAccess> access() async =>
      messagesAccess(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      messagesAccess(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<DraftOutcome> draft(MessageDraft draft) async =>
      switch (await _api.draft(draft.recipients, draft.text)) {
        AppleMessageDraftOutcome.saved => DraftOutcome.saved,
        AppleMessageDraftOutcome.sent => DraftOutcome.sent,
        AppleMessageDraftOutcome.cancelled => DraftOutcome.cancelled,
      };
}

/// Messages on macOS: Messages over Apple Events, which lists the
/// conversations and sends, its permission the system's Automation prompt;
/// and the history under it, read from Messages' own database.
class MacMessages extends MessagesIntegration implements SendsMessages {
  final _api = AppleMessagesApi();

  @override
  final List<Integration> children = [MacMessageHistory()];

  @override
  Future<IntegrationAccess> access() async =>
      messagesAccess(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      messagesAccess(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<List<MessageChat>> chats({required int limit}) async => [
    for (final chat in await _api.chats(limit))
      MessageChat(
        id: chat.id,
        name: chat.name,
        participants: chat.participants,
        service: chat.service,
      ),
  ];

  @override
  Future<void> send(String text, {String? chatId, String? recipient}) =>
      _api.send(text, chatId, recipient);
}

/// Messages' history, `~/Library/Messages/chat.db`, which macOS lets an app
/// read only with Full Disk Access: no prompt asks for it, so the switch
/// leads to the system's settings.
class MacMessageHistory extends MessageHistoryIntegration {
  final _api = AppleMessageHistoryApi();

  @override
  Future<IntegrationAccess> access() async =>
      messagesAccess(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<List<ChatMessage>> messages(MessageQuery query) async => [
    for (final m in await _api.messages(
      query.chatId,
      query.text,
      query.before?.millisecondsSinceEpoch,
      query.limit,
    ))
      ChatMessage(
        chatId: m.chatId,
        fromMe: m.fromMe,
        sender: m.sender,
        text: m.text,
        date: DateTime.fromMillisecondsSinceEpoch(m.dateMs),
      ),
  ];
}

IntegrationAccess messagesAccess(AppleMessagesAccess access) =>
    switch (access) {
      AppleMessagesAccess.granted => IntegrationAccess.granted,
      AppleMessagesAccess.notAsked => IntegrationAccess.notAsked,
      AppleMessagesAccess.denied => IntegrationAccess.denied,
      AppleMessagesAccess.inSettings => IntegrationAccess.inSettings,
    };
