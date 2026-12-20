import "dart:async";

import "package:entoli_core/agent/llm/gemini_live_session.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure, DesktopPicture, DesktopVision;
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;
import "package:flutter/foundation.dart" show ValueListenable;

import "../command/command.dart";
import "../command/parser.dart";
import "../executor.dart";
import "../prompt.dart";
import "../status.dart";
import "reports.dart";

/// Drives the desktop with a model watching it: voice mode's
/// [GeminiLiveSession], given the desktop as its video and [DesktopTool] to
/// act on it with. What it says is shown rather than played.
///
/// Video is JPEG frames, at most one a second:
/// https://ai.google.dev/gemini-api/docs/live-api
class LiveVideoDriver implements CephalonDriver {
  LiveVideoDriver({
    required this._link,
    required this._executor,
    required this._vision,
  });

  final LiveVideoLink _link;
  final CephalonExecutor _executor;
  final DesktopVision _vision;
  static const _maxWidth = 1024;

  static const noPicture = "Nothing was done: no picture of the screen yet.";
  static const stopped = "Nothing was done: the user stopped it.";
  static const unfinished =
      "Nothing was done: the commands before these are not finished. What came "
      "of them follows.";

  final _reports = DriverReports();
  final _parser = CommandParser();
  late final _session = GeminiLiveSession(
    _link.devices.audio(),
    model: _link.model,
    endpoint: _link.endpoint,
    dial: _link.devices.dial,
    speaks: false,
    tools: const [
      (
        name: DesktopTool.name,
        description: DesktopTool.description,
        schema: DesktopTool.schema,
      ),
      (
        name: HandOffTool.name,
        description: HandOffTool.description,
        schema: HandOffTool.schema,
      ),
      (
        name: AnswerTool.name,
        description: AnswerTool.description,
        schema: AnswerTool.schema,
      ),
    ],
    run: _call,
  );
  StreamSubscription<LiveEvent>? _conversing;
  StreamSubscription<DesktopPicture>? _watching;

  /// The newest frame sent, which a call of [DesktopTool] was decided on.
  DesktopPicture? _latest;

  /// Calls of [DesktopTool] run one after another.
  var _driving = Future<void>.value();

  /// The answers to the calls not yet through. One waiting on the user is
  /// answered early, since the model may hear nothing while a call is open.
  final _calls = <Completer<String>>[];

  /// Bumped by [hush]: a call queued under an older one is not run.
  var _generation = 0;

  /// What the user said or typed last, for a call with nothing heard.
  String _words = "";
  var _closed = false;

  @override
  Stream<LiveEvent> get events => _reports.stream;

  @override
  ValueListenable<double> get level => _session.level;

  @override
  bool get canBeSpokenOver => true;

  @override
  String get asking =>
      [_reports.asking, _session.hearing].where((s) => s.isNotEmpty).join("\n");

  @override
  Future<void> open(String instructions) async {
    await _session.open(cephalonPrompt(CommandChannel.tool, instructions));
    _conversing = _session.events.listen(_onLive);
    _watching = _vision
        .frames(fps: 1, maxWidth: _maxWidth)
        .listen(
          (picture) {
            _latest = picture;
            _session.show(picture.jpeg);
          },
          onError: _blinded,
          onDone: () => _blinded(const DesktopFailure("capture")),
        );
  }

  /// The feed ended, as when the user stops sharing the screen. Nothing more
  /// is done to a desktop the model cannot see.
  void _blinded(Object why) {
    if (_closed || _reports.ended) return;
    logFailure("cephalon", "the desktop can no longer be seen", why);
    _latest = null;
    unawaited(hush());
    _reports.end(why);
  }

  @override
  void tell(String text) {
    if (_closed) return;
    _words = text;
    _reports.typed(text);
    _session.type(text);
  }

  @override
  void ask(String? prompt) {
    if (_closed || prompt == null) return;
    // Said before it was asked, so no answer to it.
    _reports.heard(_session.takeHearing());
    _words = "";
    final open = _calls.where((call) => !call.isCompleted).toList();
    if (open.isEmpty) return _session.report(prompt);
    for (final call in open) {
      call.complete(prompt);
    }
  }

  @override
  void report(String result, {ToolCalled? to}) {
    if (_closed) return;
    if (to == null) _reports.handedBack();
    _session.report(result, to: to);
  }

  @override
  void setMicrophone(bool on, {bool finish = false}) =>
      _session.setMicrophone(on, finish: finish);

  @override
  Future<void> hush() {
    _generation++;
    return _executor.stopAll();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _conversing?.cancel();
    await _watching?.cancel();
    await hush();
    await _session.close();
    _reports.end();
  }

  void _onLive(LiveEvent event) {
    switch (event) {
      case Answered(:final heard, :final said):
        _reports
          ..heard(heard)
          ..said(said);
        // Behind the commands still running, whose results belong to this
        // turn.
        _driving = _driving.then((_) => _reports.rest());
      case HandedOff(:final id, :final heard):
        final words = heard.isEmpty ? _words : heard;
        _words = "";
        words.isEmpty
            ? _session.report(nothingToHandOff, to: event)
            : _reports.handOff(id, words);
      case PromptAnswered(
        :final id,
        :final heard,
        :final prompt,
        :final answer,
      ):
        if (heard.isNotEmpty) _words = heard;
        _reports.add(
          PromptAnswered(id, heard: _words, prompt: prompt, answer: answer),
        );
      case LiveEnded(:final error):
        _reports.end(error == null ? null : LiveFailure(error));
      default:
    }
  }

  Future<String> _call(String tool, Map<dynamic, dynamic> arguments) {
    if (tool != DesktopTool.name) return Future.value("Unknown tool.");
    if (_calls.any((call) => call.isCompleted)) return Future.value(unfinished);
    final generation = _generation;
    final answer = Completer<String>();
    _calls.add(answer);
    _driving = _driving.then((_) async {
      final result = await _drive("${arguments["commands"] ?? ""}", generation);
      _calls.remove(answer);
      if (!answer.isCompleted) return answer.complete(result);
      if (!_closed) _session.report(result);
    });
    return answer.future;
  }

  /// Runs [lines], decided on the newest frame, and answers what came of
  /// them. A call queued before a stop is not run.
  Future<String> _drive(String lines, int generation) async {
    if (generation != _generation) return stopped;
    final picture = _latest;
    if (picture == null || _closed) return noPicture;
    final batch = _executor.batch(picture);
    final reports = <String>[];
    for (final command in [..._parser.feed("$lines\n"), ..._parser.close()]) {
      if (generation != _generation || _closed) {
        return [...reports, stopped].join("\n");
      }
      final result = await batch.run(command);
      _reports.ran(result);
      reports.add(result.report);
      if (command is FinishCommand && result.outcome == Outcome.done) break;
    }
    return [
      if (reports.isEmpty) "No commands were given.",
      ...reports,
      "Status:\n${_executor.statusBlock(_latest ?? picture)}",
    ].join("\n");
  }
}
