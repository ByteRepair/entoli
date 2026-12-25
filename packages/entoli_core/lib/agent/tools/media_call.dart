import "dart:convert";

import "package:path/path.dart" as p;

import "../../model/agent_backend.dart";
import "../../model/file_tools.dart" show outsideWorkspaces;
import "../../model/media_tools.dart";
import "../../model/mime.dart" show attachmentMime;
import "../../model/shell.dart";
import "../approval_gate.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "turn.dart";

/// What the three media tools share: the port they run through, the gate the
/// call goes behind, and the way a shim result is worded for the model.
abstract class MediaToolBase extends AgentTool {
  MediaToolBase(super.offer);

  /// The port this tool runs through on [turn].
  MediaPorts? portOf(Turn turn) => turn.mediaTools;

  /// The files a call reads, kept inside the workspaces or the folders the
  /// user granted; a path the agent cannot reach is refused before any work
  /// runs.
  Future<String?> unreachable(Turn turn, String path) async {
    final granted = [
      ...(await turn.gate.permissions()).writableDirs,
      ?turn.attachmentsDir,
      ...turn.readOnlyDirs,
    ];
    if (!outsideWorkspaces(
      path,
      turn.workspace,
      turn.projectWorkspace,
      granted: granted,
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

  /// Runs [op] with [args] behind the gate on [gatePath], answering [call].
  ///
  /// [word] turns the shim's result into the model's answer; the shim's own
  /// JSON, indented, is the default. [attach] is how many of the image files
  /// the call wrote to show the model, saved the way a screenshot is.
  Stream<AgentEvent> runMedia({
    required LlmToolCall call,
    required Turn turn,
    required String op,
    required Map<String, Object?> args,
    required String gatePath,
    Future<String> Function(Object? result)? word,
    int? attach,
  }) async* {
    final say =
        word ??
        (result) async => const JsonEncoder.withIndent("  ").convert(result);
    final port = portOf(turn)!;
    final images = <ImageEvent>[];
    final outcome = GateOutcome();
    yield* turn.gate.path(
      call,
      gatePath,
      name,
      () async {
        final handle = port.call(op, args);
        final result = await turn.untilStopped(handle.outcome);
        if (result == null) {
          handle.cancel();
          return const ShellResult(
            returnCode: -1,
            output: "",
            exceptionInfo: "Stopped.",
          );
        }
        if (!result.ok) {
          return ShellResult.failed(
            result.stopped
                ? "Stopped."
                : result.error ?? "The media library failed.",
          );
        }
        if (attach != null && turn.seesImages && turn.savesResources) {
          for (final path in filesOf(result.result).take(attach)) {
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
        return ShellResult(returnCode: 0, output: await say(result.result));
      },
      outcome,
      granted: [
        ...(await turn.gate.permissions()).writableDirs,
        ?turn.attachmentsDir,
      ],
      ruleSubject: gatePath,
    );
    for (final image in images) {
      yield image;
    }
    yield ToolResultEvent(outcome.resultOf(call));
  }
}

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
    if (!const {
      "action",
      "path",
      "inputs",
      "output",
      "overlay",
      "description",
    }.contains(key))
      key: value,
  ...extra,
};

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
