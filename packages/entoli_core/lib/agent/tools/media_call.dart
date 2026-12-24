import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/agent_backend.dart";
import "../../model/file_tools.dart" show outsideWorkspaces;
import "../../model/mime.dart" show sniffMime;
import "../../model/media_tools.dart";
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../approval_gate.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "turn.dart";

/// What the three media tools share: the port they run through, the gate the
/// call goes behind, and the way a shim result is worded for the model.
abstract class MediaToolBase extends AgentTool {
  MediaToolBase(super.offer);

  /// The port this tool runs through on [turn].
  MediaPorts? portOf(Turn turn);

  /// The files a call reads or writes, kept inside the workspaces or the
  /// folders the user granted; a path the agent cannot reach is refused before
  /// any work runs.
  Future<String?> unreachable(
    Turn turn,
    String path, {
    bool write = false,
  }) async {
    final granted = [
      ...(await turn.gate.permissions()).writableDirs,
      if (!write) ...[?turn.attachmentsDir, ...turn.readOnlyDirs],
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

  /// Runs [op] with [args] behind the gate on [gatePath], answering [call].
  ///
  /// [word] turns the shim's result into the model's answer. [attach] names
  /// files the call wrote to show the model, saved the way a screenshot is,
  /// where the model reads images.
  Stream<AgentEvent> runMedia({
    required LlmToolCall call,
    required Turn turn,
    required String op,
    required Map<String, Object?> args,
    required String gatePath,
    String? ruleSubject,
    required Future<String> Function(Object? result) word,
    List<String> Function(Object? result)? attach,
  }) async* {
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
          for (final path in attach(result.result)) {
            final file = turn.fs.file(path);
            if (!file.existsSync()) continue;
            final bytes = await file.readAsBytes();
            if (bytes.isEmpty) continue;
            images.add(
              await turn.saved(
                LlmAttachment(
                  filename: p.basename(path),
                  mimeType: sniffMime(bytes, name: p.basename(path)) ??
                      "application/octet-stream",
                  bytes: bytes,
                ),
              ),
            );
          }
        }
        return ShellResult(returnCode: 0, output: await word(result.result));
      },
      outcome,
      granted: [
        ...(await turn.gate.permissions()).writableDirs,
        ?turn.attachmentsDir,
      ],
      ruleSubject: ruleSubject ?? gatePath,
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

/// A request argument list: the map plus the optional values that are not
/// null, so the shim sees only what the model asked for.
Map<String, Object?> request(
  LlmToolCall call, [
  Map<String, Object?> extra = const {},
]) => {...(decodeArgs(call.argumentsJson) ?? const {}), ...extra};

/// A path argument resolved through the turn, or null where missing.
String? pathArg(LlmToolCall call, String key, Turn turn) {
  final path = stringArg(call.argumentsJson, key);
  return path == null ? null : turn.resolvePath(path);
}
