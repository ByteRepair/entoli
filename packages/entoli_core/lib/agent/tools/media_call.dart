import "dart:convert";

import "package:path/path.dart" as p;

import "../../model/agent_backend.dart";
import "../../model/file_tools.dart"
    show inAttachments, outsideWorkspaces, readOnlyAttachment;
import "../../model/mime.dart" show attachmentMime;
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../approval_gate.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "turn.dart";

/// The files a call reads, kept inside the workspaces or the folders the user
/// granted; a path the agent cannot reach is refused before any work runs.
/// The media tools' and `image_generation`'s references' rule.
Future<String?> unreachable(Turn turn, String path) async {
  if (!outsideWorkspaces(
    path,
    turn.workspace,
    turn.projectWorkspace,
    granted: await _reachable(turn),
  )) {
    return null;
  }
  return "The path is outside the workspaces: $path. Copy it in, or grant "
      "its folder with add_directory first.";
}

/// The first of [paths] the agent cannot reach, or null when all are.
Future<String?> unreachableAll(Turn turn, Iterable<String> paths) async {
  for (final path in paths) {
    final problem = await unreachable(turn, path);
    if (problem != null) return problem;
  }
  return null;
}

/// What the three media tools share: the port they run through, the gate the
/// call goes behind, and the way a shim result is worded for the model.
abstract class MediaToolBase extends AgentTool {
  MediaToolBase(super.offer);

  /// Runs [op] with [args] behind the gate on [gatePath], answering [call].
  ///
  /// [word] turns the shim's result into the model's answer; the shim's own
  /// JSON, indented, is the default. [attach] is how many of the image files
  /// the call wrote to show the model, saved the way a screenshot is.
  /// [writes] is whether the call writes [gatePath]; a write reaches only the
  /// folders the user granted and never the chat's read-only attachments. A
  /// write is staged by the port under the chat's `.entoli-tmp` and lands at
  /// its destination only if it succeeds.
  Stream<AgentEvent> runMedia({
    required LlmToolCall call,
    required Turn turn,
    required String op,
    required Map<String, Object?> args,
    required String gatePath,
    Future<String> Function(Object? result)? word,
    int? attach,
    bool writes = true,
  }) async* {
    if (writes && inAttachments(gatePath, turn.attachmentsDir)) {
      yield toolFailed(call, readOnlyAttachment(gatePath));
      return;
    }
    final say =
        word ??
        (result) async => const JsonEncoder.withIndent("  ").convert(result);
    final port = turn.mediaTools!;
    final images = <ImageEvent>[];
    final outcome = GateOutcome();
    final stagingRoot =
        turn.shell.tmpDirFor(turn.workspace) ??
        p.join(turn.workspace, ".entoli-tmp");
    yield* turn.gate.path(
      call,
      gatePath,
      name,
      () async {
        final mediaCall = port.call(
          op,
          args,
          stagingRoot: writes ? stagingRoot : null,
        );
        final result = await turn.untilStopped(mediaCall.outcome);
        if (result == null) {
          mediaCall.cancel();
          return ShellResult.failed("Stopped.");
        }
        if (!result.ok) {
          return ShellResult.failed(
            result.error ?? "The media library failed.",
          );
        }
        final committed = result.result;
        if (attach != null && turn.seesImages && turn.savesResources) {
          for (final path in filesOf(committed).take(attach)) {
            final file = turn.fs.file(path);
            if (!file.existsSync()) continue;
            final bytes = await file.readAsBytes();
            if (bytes.isEmpty) continue;
            final name = p.basename(path);
            final mime = attachmentMime(name, bytes);
            if (!mime.startsWith("image/")) continue;
            images.add(
              await turn.saved(
                LlmAttachment(filename: name, mimeType: mime, bytes: bytes),
              ),
            );
          }
        }
        return ShellResult(returnCode: 0, output: await say(committed));
      },
      outcome,
      granted: writes ? await _writeGranted(turn) : await _writable(turn),
      ruleSubject: gatePath,
    );
    for (final image in images) {
      yield image;
    }
    yield ToolResultEvent(outcome.resultOf(call));
  }
}

/// The directories a media call may read beside the workspaces: the turn's
/// writable grants, the chat's attachments and the read-only trees.
Future<List<String>> _reachable(Turn turn) async => [
  ...(await turn.gate.permissions()).writableDirs,
  ?turn.attachmentsDir,
  ...turn.readOnlyDirs,
];

/// Where a media call may read without asking: [_reachable] minus the
/// read-only trees, which are readable but never a grant.
Future<List<String>> _writable(Turn turn) async => [
  ...(await turn.gate.permissions()).writableDirs,
  ?turn.attachmentsDir,
];

/// Where a media call may write without asking: the folders the user granted
/// and nothing else — not the chat's attachments, which are read-only.
Future<List<String>> _writeGranted(Turn turn) async =>
    (await turn.gate.permissions()).writableDirs;

/// The paths a shim result names as files it wrote, in order.
List<String> filesOf(Object? result) {
  if (result is! Map) return const [];
  final files = result["files"];
  if (files is List) {
    return [
      for (final path in files)
        if (path is String) path,
    ];
  }
  final output = result["output"];
  return output is String ? [output] : const [];
}

/// The model's arguments minus the tools' control fields, with [extra] added:
/// the shim's request object.
Map<String, Object?> shimArgs(
  Map<String, dynamic> args, [
  Map<String, Object?> extra = const {},
]) => {
  for (final MapEntry(:key, :value) in args.entries)
    if (key != "action" && key != "description") key: value,
  ...extra,
};

/// [call]'s action and decoded arguments, or the refusal to answer with when
/// the action is not one of [actions].
({Map<String, dynamic> args, String action, String? refusal}) parseAction(
  LlmToolCall call,
  String tool,
  Iterable<String> actions,
) {
  final args = decodeArgs(call.argumentsJson);
  final action = args == null ? null : argString(args, "action");
  if (args != null && action != null && actions.contains(action)) {
    return (args: args, action: action, refusal: null);
  }
  return (
    args: const <String, dynamic>{},
    action: "",
    refusal:
        'The $tool tool takes {"action": one of '
        '${actions.map((a) => '"$a"').join(", ")}, ...}.',
  );
}

/// A non-empty string argument from already-decoded [args].
String? argString(Map<String, dynamic> args, String key) {
  final value = args[key];
  return value is String && value.isNotEmpty ? value : null;
}

/// A path argument resolved through [turn], or null where missing.
String? pathArg(Map<String, dynamic> args, String key, Turn turn) {
  final path = argString(args, key);
  return path == null ? null : turn.resolvePath(path);
}

/// The strings of a JSON array argument, or null where it is not one.
List<String>? stringListArg(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is String && item.isNotEmpty) item,
      ]
    : null;
