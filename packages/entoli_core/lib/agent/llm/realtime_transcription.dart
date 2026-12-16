import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:http/http.dart" as http;

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "../../model/voice.dart";
import "http_stream.dart";

/// OpenAI's Realtime API writing down what it hears and answering nothing.
///
/// The service does not cut the speech up: everything said until the
/// microphone shuts is one utterance, heard as it goes.
class RealtimeTranscription implements ListeningSession {
  RealtimeTranscription._(this._call);

  /// Opens the microphone, shut, and the call. `/realtime/calls` takes a
  /// transcription session only by a secret made for one.
  static Future<RealtimeTranscription> start(
    LiveCall call, {
    required String model,
    String? context,
    required http.Client client,
    required Uri baseUrl,
    required Map<String, String> headers,
  }) async {
    final session = RealtimeTranscription._(call);
    try {
      final offer = await call.offer("oai-events");
      final made = await postStream(
        client,
        under(baseUrl, "realtime/client_secrets"),
        headers: {"content-type": "application/json", ...headers},
        body: {
          "session": {
            "type": "transcription",
            "audio": {
              "input": {
                "transcription": {"model": model, "prompt": ?context},
              },
            },
          },
        },
      );
      final secret = jsonDecode(await made.stream.bytesToString())["value"];
      final answer = await sendChecked(
        client,
        http.Request("POST", under(baseUrl, "realtime/calls"))
          ..headers.addAll({
            "authorization": "Bearer $secret",
            "content-type": "application/sdp",
          })
          // As bytes: a string body has a charset added to its type.
          ..bodyBytes = utf8.encode(offer),
      );
      await call.accept(await answer.stream.bytesToString());
    } catch (_) {
      await session.dispose();
      rethrow;
    }
    call.messages.listen(
      session._read,
      onError: (Object _) => session._dropped(),
      onDone: session._dropped,
      cancelOnError: true,
    );
    return session;
  }

  final LiveCall _call;
  final _events = StreamController<VoiceEvent>();

  /// Each utterance so far, by the service's id for it.
  final _hearing = <String, String>{};

  /// The last utterance, once the service has taken it as finished.
  String? _last;

  /// The end of the speech is still on its way when the microphone shuts.
  static const _underWay = Duration(milliseconds: 300);
  Timer? _finishing;
  var _listening = false;
  var _closed = false;

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level => _call.level;

  void _read(String message) {
    if (_closed) return;
    final Object? event;
    try {
      event = jsonDecode(message);
    } on FormatException {
      return logFailure("voice", "a live event was not JSON");
    }
    switch (event) {
      case {
        "type": "conversation.item.input_audio_transcription.delta",
        "item_id": final String item,
        "delta": final String more,
      }:
        final said = _hearing[item] = "${_hearing[item] ?? ""}$more";
        _events.add(VoiceHearing(said.trim()));
      case {"type": "input_audio_buffer.committed", "item_id": final String id}:
        _last = id;
      case {
        "type": "conversation.item.input_audio_transcription.completed",
        "item_id": final String item,
        "transcript": final String said,
      }:
        _events.add(VoiceEvent.settled(said));
        _heardOut(item);
      case {
        "type": "conversation.item.input_audio_transcription.failed",
        "item_id": final String item,
      }:
        logFailure("voice", "an utterance was not put into words");
        _heardOut(item);
      case {"type": "error", "error": final Map error}:
        logFailure("voice", "a live event was refused", error["code"]);
    }
  }

  void _heardOut(String item) {
    _hearing.remove(item);
    if (item == _last && !_listening) _events.add(const VoiceHeardOut());
  }

  void _dropped() {
    if (_closed) return;
    _events.add(
      _listening
          ? const VoiceFailed("The transcription dropped.")
          : const VoiceHeardOut(),
    );
  }

  @override
  Future<void> setListening(bool on, {bool finish = false}) async {
    if (_closed || on == _listening) return;
    _listening = on;
    _call.setMicrophone(on);
    _finishing?.cancel();
    if (on) return;
    _finishing = Timer(
      _underWay,
      () => _call.send(jsonEncode({"type": "input_audio_buffer.commit"})),
    );
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _finishing?.cancel();
    await _call.close();
    unawaited(_events.close());
  }
}
