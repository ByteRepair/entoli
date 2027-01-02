import "dart:typed_data";

import "package:file/file.dart";

import "../../model/agent_backend.dart";
import "../../model/agent_browser.dart";
import "../../model/ask.dart";
import "../../model/file_tools.dart";
import "../../model/permission.dart" show ApproveMode;
import "../../model/plan.dart" show PlanState;
import "../../model/turn_action.dart";
import "../../model/shell.dart";
import "../../model/delegation.dart";
import "../../model/media_tools.dart";
import "../../model/todo.dart";
import "../../model/trigger_manager.dart" show TriggerRegistry;
import "../../model/web_search.dart";
import "../../model/app_settings.dart" show SettingsEditor;
import "../../model/mcp_server_editor.dart";
import "../approval_gate.dart";
import "../background_jobs.dart";
import "../builtin_options.dart";
import "../llm/hosted_models.dart" show ImageGenerator;
import "../llm/llm_client.dart";
import "../memory/instructions.dart" show LoadedInstructions;
import "../memory/store.dart";
import "grant_nudge.dart";

/// What a running tool may reach of the turn it runs in. An optional
/// collaborator a turn has none of is null, and the tool that needs it is not
/// offered — [AgentTool.offered] reads the same fact off the offer — so a tool
/// reads its own with `!`. `BuiltinAgent` is the one implementation.
abstract interface class Turn {
  String get workspace;

  /// Shared between the project's chats where it is shared, the chat's own
  /// where it is not.
  String get projectWorkspace;

  /// A file-tool path, resolved through the workspaces, the guest root and
  /// the shell's home.
  String resolvePath(String path);

  Shell get shell;

  /// The project's own command variables, layered over the app's.
  Map<String, String> get environment;

  /// The project, for a per-project rootfs; null for the default and users'.
  String? get project;

  List<String> get readOnlyDirs;

  BuiltinOptions get options;

  FileSystem get fs;

  /// The app's own data directory, which no grant may reach; null where a test
  /// does not exercise the refusal.
  String? get dataDir;

  /// The files the model has read, as they stood when it read them: what
  /// `write` and `edit` check an existing file against.
  Map<String, FileStamp> get readFiles;

  /// The rules and the approval mode, between a call and its run.
  ApprovalGate get gate;

  /// Which folders this turn's `bash` results have suggested
  /// `add_directory` for, and how often it asked to leave the sandbox in
  /// each.
  GrantNudges get grantNudges;

  /// The task list this turn's `todo` calls last wrote; null until one has,
  /// so a list an earlier turn left is not this one's to finish.
  TodoList? get todos;
  set todos(TodoList? list);

  /// The chat's plan as it stands, for the tools that keep its work going.
  PlanState? get planState;

  /// Puts questions to the user; one answer per question, null where they
  /// answered nothing.
  Future<List<String?>> Function(AskRequest request) get answer;

  /// The chat's `resources/`, read-only to the agent; null on a sub-agent.
  String? get attachmentsDir;

  bool get seesImages;
  bool get seesPdfs;

  /// How a `read` pulls in the instructions above a file.
  MemorySettings get memory;

  /// The AGENTS.md files already in front of the model; a read adds what it
  /// pulls in, so the same file is never injected twice.
  LoadedInstructions get loadedInstructions;

  /// Marks an instruction file first reached by this conversation; null
  /// treats every finding as new.
  bool Function(String path)? get claimInstruction;

  MemoryStore? get memoryStore;

  /// What a saved memory is stamped with: the chat that wrote it.
  String? get memoryChat;

  WebSearch? get webSearch;

  /// The bundled PDF, media and image libraries; null where this build has
  /// none, which withholds their tools.
  MediaPorts? get mediaTools;

  BrowserTab? get browser;

  /// The mode the browser's navigation and actions are gated by, in place
  /// of the turn's own.
  ApproveMode get browserApprove;

  Future<String> Function(String path, String entryFile, {String? artifactId})?
  get saveArtifact;
  ImageGenerator? get generateImage;
  Future<({String installId, String name})> Function(String path, String? name)?
  get packageSkill;
  TriggerRegistry? get registerTrigger;
  ChatJobs? get backgroundJobs;
  SettingsEditor? get editSettings;

  /// What the MCP tools change the servers through; null withholds them.
  McpServerEditor? get editMcp;

  Delegation? get delegation;

  bool get cancelled;

  /// Whether the user asked to be read now since this step began: what the
  /// step is blocked on ends, and what was steered is read at the step after.
  bool get preempted;

  /// [wait], or null where the turn is stopped first.
  Future<T?> untilStopped<T>(Future<T> wait);

  /// Stop the loop after the batch this call is in, without asking the model
  /// again.
  void endTurn();

  /// Whether there is somewhere to keep what a tool shows: a sub-agent's
  /// images are dropped.
  bool get savesResources;

  /// [image] saved under the chat's `resources/`, as the event that puts it
  /// on the reply — and on the call's result, for the model.
  Future<ImageEvent> saved(LlmAttachment image);

  /// [bytes] saved under the chat's `resources/` as [filename], answering
  /// the resource's name, with nothing put on the reply or shown the model.
  Future<String> storeResource(String filename, Uint8List bytes);

  /// [action]'s result: the call waits on it while the work runs, output
  /// reported as it prints, and a stop or a steer read now ends the wait. See
  /// [TurnAction] for the two things a user may do to a call while it runs.
  Future<ShellResult> perform(TurnAction action);
}
