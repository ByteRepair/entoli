import "dart:async";

import "package:entoli_core/agent/conversation_prompt.dart"
    show conversationSoFar, workReport;
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart"
    show Asked, ClassifierRequest;
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../devices/chat.dart";
import "../hosted_chat.dart";
import "../session_chat.dart";
import "cephalon_transcript.dart";

/// A session's side of the chat it runs over: what was asked and answered
/// lands there as exchanges, and what is handed to the agent as a turn.
class CephalonConversation {
  CephalonConversation(
    this._ref, {
    required this._chatId,
    required ChatMeta? meta,
    required this._isOn,
    required this._onOpened,
    required this._onReport,
    required void Function(Phrase why) fail,
  }) {
    _session = SessionChat(
      _ref,
      meta: meta,
      current: () => _chatId,
      isOn: _isOn,
      fail: fail,
      adopt: (id) {
        _chatId = id;
        follow();
        _onOpened();
      },
    );
  }

  final Ref _ref;
  final bool Function() _isOn;

  /// The first words made a chat.
  final void Function() _onOpened;

  /// The agent finished, or could not start, what it was handed.
  final void Function(String report) _onReport;

  late final SessionChat _session;
  final _transcript = CephalonTranscript();
  ProviderSubscription<ChatViewState>? _following;

  /// The chat written into, null before the first words made one.
  String? get chatId => _chatId;
  String? _chatId;

  /// A hand-off's turn is running, and its end is to be reported.
  bool get handedOff => _handedOff;
  bool _handedOff = false;

  /// The conversation so far, which the driver starts from.
  String get soFar {
    final talk = conversationSoFar(
      _session.view?.chat?.messages ?? const <Message>[],
    );
    return talk.isEmpty ? "" : "The conversation so far:\n$talk";
  }

  /// What the user asked, as the classifier reads it.
  ClassifierRequest? get request => ClassifierRequest.of(
    asked: Asked.fromLog(
      _session.view?.chat?.messages ?? const <Message>[],
      null,
    ).steer(_transcript.asking),
  );

  /// Watches the chat for the end of a hand-off's turn.
  void follow() {
    final id = _chatId;
    if (id == null) return;
    _following?.close();
    _following = _ref.listen<ChatViewState>(
      _ref.read(heldChatProvider(id)).view,
      _changed,
    );
  }

  void _changed(ChatViewState? was, ChatViewState now) {
    if (!_isOn() || !_handedOff || was == null) return;
    if (was.isRunning && !now.isRunning) {
      _handedOff = false;
      _onReport(workReport(now.chat?.messages.lastOrNull));
    }
  }

  /// New words of the user's. Where others still wait on their answer these
  /// join them, since a hand-off may yet carry those.
  Future<void> ask(String words) async {
    if (_transcript.onlyAnswered) await land();
    _transcript.asked(words);
  }

  /// Words the driver heard itself, already in order with its answers.
  void heard(String words) => _transcript.asked(words);

  void answered(String text) => _transcript.answered(text);

  void acted(String command, String outcome) =>
      _transcript.acted(command, outcome);

  /// What is held, as one exchange: the user's words and the driver's
  /// answer, with what it did under it.
  Future<void> land() async {
    final exchange = _transcript.take();
    if (exchange == null) return;
    await (await open())?.exchange(exchange);
  }

  /// The user's own words go to the agent as an ordinary turn, which steers
  /// the one running where one is. What the driver has said and done by now
  /// lands with what comes of it, so the chat holds those words once, ahead
  /// of it.
  Future<void> handOff(String words) async {
    _transcript.handedOff(words);
    final chat = await open();
    if (chat == null || !_isOn()) return;
    _handedOff = true;
    try {
      await chat.send(words);
    } catch (e) {
      _handedOff = false;
      logFailure("cephalon", "the hand-off was not sent", e);
      _onReport("The work could not start: $e");
    }
  }

  /// The chat, made first where there is none.
  Future<HostedChat?> open() => _session.hosted();

  Future<void> close() async {
    if (_ref.mounted) await land();
    _following?.close();
    _following = null;
  }
}
