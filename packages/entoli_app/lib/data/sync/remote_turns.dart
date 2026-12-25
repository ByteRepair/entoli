import "package:entoli_core/agent/memory/store.dart" show Memories;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart" show Attachment, ChatState;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/prompt_library.dart";

/// What a chat's home device does when the mirror holding it drives a turn,
/// registered on the hub by the container as the hub cannot reach
/// `ChatController`.
abstract interface class RemoteTurns {
  void prompt(
    String chatId,
    String text, {
    List<Attachment> attachments,
    bool queue,
  });
  void resume(String chatId);
  void abort(String chatId);

  /// Stop the call [callId]'s work in [chatId]: a command a turn waits on,
  /// or a sub-agent answering it.
  void stopCall(String chatId, String callId);

  /// Let the call [callId] run on in the background, answered at once.
  void backgroundCall(String chatId, String callId);

  /// Read the say [messageId] steering [chatId]'s turn now.
  void steerNow(String chatId, String messageId);
  void approve(String chatId, String approvalId, bool allow);
  void answer(String chatId, String requestId, List<String?> answers);
  void editResend(String chatId, String messageId, String text);
  void regenerate(String chatId, String messageId);
  void react(String chatId, String messageId, String emoji);
  void setCardState(String chatId, String callId, Map<String, dynamic>? state);

  /// Keeps what a mirror's setup card took for MCP server [server] in chat
  /// [chatId]: whether the server then asks for a sign-in, or null where the
  /// chat has no such server.
  Future<bool?> setUpMcp(
    String chatId,
    String server, {
    Map<String, String> values,
    String? tokens,
  });
  void stepThread(String chatId, String messageId, int step);
  void deleteThread(String chatId, String messageId);
  Future<void> saveState(
    String chatId,
    ChatState state, {
    required bool reanchor,
  });
  Future<void> saveMeta(String chatId, ChatMeta meta);
  Future<void> retitle(String chatId, String title);
  Future<void> delete(String chatId);

  /// Whether a turn is running in the chat, and when it no longer is.
  bool isBusy(String chatId);
  Future<void> idle(String chatId);

  /// The chat was rewritten under whatever has it open, which reads it again
  /// once no turn is running in it.
  Future<void> reload(String chatId);

  /// A chat made in [project] with [meta] for a paired device to say the
  /// first thing in.
  Future<String> startChat(String? project, {ChatMeta? meta});
  ProjectSettings projectSettings(String? project);
  AppSettings get appSettings;

  /// Whether this device's driver enforces the sandbox.
  bool get sandboxed;
  Future<void> writeProject(String? project, ProjectSettings settings);
  Future<void> createProject(String name);
  Future<void> deleteProject(String name);
  PromptLibrary library(String? project);
  Memories memories(String? project);
}
