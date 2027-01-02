import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart" show protected;
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/openai_client.dart" show inlineText;

import "../../../random_token.dart";
import "../mcp_tool_bridge.dart";
import "cli.dart";

/// A [CliProcessSession] whose program takes Entoli's tools only over the MCP
/// bridge: its own tool loop is off, a call it makes arrives as a
/// [HeldToolCall], the reply carrying those calls ends the exchange with
/// [LlmStop.toolUse], and the loop's results are what the program is told next.
///
/// How a program receives a call and carries on after it is its own —
/// Copilot's server sends the call over HTTP, Antigravity registers the tool
/// on its agent. What is shared is here: the
/// call ids, the reply a held call becomes, what is said while the loop is busy
/// with tools, and how a turn ends.
abstract class BridgeCliSession extends CliProcessSession {
  BridgeCliSession(super.spec, super.name, {required this.prefix});

  /// The head of every call id, naming the program: `copilot`, `agy`.
  final String prefix;

  /// What makes this session's call ids its own, as the loop keys sub-agents
  /// and jobs by a call's id.
  final _tag = randomToken(6);
  var _nextCall = 0;

  ToolBridge? _bridge;

  /// Calls the program made that no reply has carried yet.
  final _queued = <String, HeldToolCall>{};

  /// Calls handed to the loop, by id, waiting on its results.
  final _reported = <String, HeldToolCall>{};

  /// Chunks said after calls went out, said at the head of the next reply.
  final _late = <LlmChunk>[];

  final _text = StringBuffer();
  final _reasoning = StringBuffer();
  LlmUsage? _usage;
  var _handOutPending = false;

  /// Binds the bridge for the session's tools, so each call the program makes
  /// is queued for the reply it becomes. Null where the session offers none.
  @protected
  Future<ToolBridge?> openBridge(BindToolBridge bind) async {
    final tools = spec.tools;
    if (tools.isEmpty) return null;
    return _bridge = await bind(tools, _held);
  }

  @override
  bool get midTurn => super.midTurn || _reported.isNotEmpty;

  @override
  List<String> get held => _reported.keys.toList();

  @override
  void replay(StreamController<LlmChunk> out) {
    for (final chunk in _late) {
      out.add(chunk);
    }
    _late.clear();
  }

  @override
  void answer(List<LlmMessage> results) {
    for (final result in results) {
      _reported.remove(result.toolCallId)?.answer(result);
    }
    _handOutSoon();
  }

  /// A call the program made over the bridge: queued for the reply it ends.
  void _held(HeldToolCall call) {
    if (!alive) {
      call.fail(HeldToolCall.stopped);
      return;
    }
    if (current == null && _reported.isEmpty) {
      // A call with no reply to put it in: the program went on without
      // Entoli's loop, and what it holds is no longer the conversation the
      // loop has.
      strayed();
      _dropHeld();
      call.fail(HeldToolCall.stopped);
      return;
    }
    _queued["${prefix}_${_tag}_${++_nextCall}"] = call;
    _handOutSoon();
  }

  /// Hands out the calls that arrived together as one reply, once whatever
  /// came with them is read.
  void _handOutSoon() {
    final out = current;
    if (out == null || _queued.isEmpty || _handOutPending) return;
    _handOutPending = true;
    Timer.run(() {
      _handOutPending = false;
      if (!identical(current, out) || _queued.isEmpty) return;
      final calls = {..._queued};
      _queued.clear();
      _reported.addAll(calls);
      end(
        last: LlmCompletion(
          stop: LlmStop.toolUse,
          usage: _usage,
          message: _reply([
            for (final MapEntry(key: id, value: call) in calls.entries)
              LlmToolCall(
                id: id,
                name: call.name,
                argumentsJson: jsonEncode(call.arguments ?? const {}),
              ),
          ]),
        ),
      );
    });
  }

  /// The assistant message of this turn's reply, with its [calls].
  LlmMessage _reply(List<LlmToolCall> calls) => LlmMessage(
    role: LlmRole.assistant,
    text: _text.toString(),
    reasoning: _reasoning.isEmpty ? null : _reasoning.toString(),
    toolCalls: calls,
  );

  /// Whether the model has said anything this turn, so far.
  @protected
  bool get said => _text.isNotEmpty;

  /// A piece of text the program said, streamed to the exchange in progress.
  @protected
  void sayText(String delta) => _say(delta, _text, LlmTextChunk.new);

  /// A piece of what the program thought, streamed to the exchange in progress.
  @protected
  void sayReasoning(String delta) =>
      _say(delta, _reasoning, LlmReasoningChunk.new);

  void _say(String delta, StringBuffer said, LlmChunk Function(String) chunk) {
    final out = current;
    if (out != null) {
      said.write(delta);
      out.add(chunk(delta));
    } else if (_reported.isNotEmpty) {
      // The loop is running the calls it was given: what the program says
      // meanwhile is at the head of its next reply.
      said.write(delta);
      _late.add(chunk(delta));
    } else {
      // Output with nowhere to go: the program went on without Entoli's loop,
      // and what it holds is no longer the conversation the loop has.
      strayed();
      _dropHeld();
      end();
    }
  }

  /// What the turn has cost so far.
  @protected
  void setUsage(LlmUsage usage) => _usage = usage;

  /// What a usage object of [fields] is, each count read by the key its
  /// program spells it with.
  @protected
  LlmUsage usageOf(
    Map fields, {
    required String input,
    required String output,
    String? cacheRead,
    String? cacheWrite,
  }) {
    int n(String? key) {
      final value = key == null ? null : fields[key];
      return value is num ? value.toInt() : 0;
    }

    return LlmUsage(
      inputTokens: n(input),
      outputTokens: n(output),
      cacheReadTokens: n(cacheRead),
      cacheWriteTokens: n(cacheWrite),
    );
  }

  /// Ends the turn under way with [stop]: the program said what it had to say
  /// and is waiting on Entoli now. Calls it still holds are answered as
  /// stopped — it is not waiting on them any more.
  @protected
  void completeTurn({LlmStop stop = LlmStop.answered}) {
    _dropHeld();
    end(
      last: LlmCompletion(stop: stop, usage: _usage, message: _reply(const [])),
    );
  }

  @override
  void failWith(Object error) {
    _dropHeld();
    super.failWith(error);
  }

  /// Answers every call the program still waits on as stopped, so the bridge
  /// is not left hanging on one Entoli is never going to answer.
  void _dropHeld() {
    for (final call in _queued.values) {
      call.fail(HeldToolCall.stopped);
    }
    for (final call in _reported.values) {
      call.fail(HeldToolCall.stopped);
    }
    _queued.clear();
    _reported.clear();
  }

  /// Clears what the turn has said, with it.
  @override
  void end({LlmChunk? last, Object? error}) {
    _text.clear();
    _reasoning.clear();
    _usage = null;
    _late.clear();
    super.end(last: last, error: error);
  }

  @override
  Future<void> release() async {
    _dropHeld();
    // Last, so a bridge that has closed is a session that is wholly gone.
    await _bridge?.close();
  }

  /// What the program is told of [rest]: one nothing has been sent to yet the
  /// conversation so far as a transcript and the trailing user turns, one
  /// already under way only what is new.
  @protected
  String promptFor(List<LlmMessage> rest) {
    if (!fresh) {
      return [for (final message in rest) _messageText(message)].join("\n\n");
    }
    final (:history, :tail) = splitTail(rest);
    final parts = [for (final message in tail) _messageText(message)];
    return [
      if (history.isNotEmpty) transcriptOf(history),
      if (parts.isEmpty) carryOn else parts.join("\n\n"),
    ].join("\n\n");
  }

  /// A message as text, with an attachment the program cannot be sent as a
  /// note naming it.
  String _messageText(LlmMessage message) {
    final blocks = [
      for (final file in message.attachments)
        if (file.isBlock) "(attached: ${file.filename}, ${file.mimeType})",
    ];
    final said = inlineText(message);
    return [if (said.isNotEmpty) said, ...blocks].join("\n");
  }
}
