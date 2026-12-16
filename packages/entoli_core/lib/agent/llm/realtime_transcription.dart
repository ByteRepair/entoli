import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:http/http.dart" as http;

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "../../model/voice.dart";
import "http_stream.dart";
import "live_message.dart";
import "service_transcription.dart";

/// OpenAI's Realtime API writing down what it hears and answering nothing.
///
/// The service does not cut the speech up: everything said until the
/// microphone shuts is one utterance, heard as it goes.
class RealtimeTranscription extends ServiceTranscription {
  RealtimeTranscription(
    this._call, {
    required this._model,
    required this._client,
    required this._baseUrl,
    required this._headers,
    this._context,
  });

  final LiveCall _call;
  final String _model;
  final http.Client _client;
  final Uri _baseUrl;
  final Map<String, String> _headers;
  final String? _context;

  /// Each utterance so far, by the service's id for it.
  final _said = <String, String>{};

  /// Utterances the service was told are finished and has not written down.
  var _owed = 0;

  /// The end of the speech is still on its way when the microphone shuts.
  static const _underWay = Duration(milliseconds: 300);
  Timer? _finishing;

  @override
  ValueListenable<double> get level => _call.level;

  @override
  Future<void> begin() async {
    // At once: the user is not heard until both are there.
    final [offer, secret] = await Future.wait([
      _call.offer("oai-events"),
      _secret(),
    ], eagerError: true);
    final answer = await sendChecked(
      _client,
      http.Request("POST", under(_baseUrl, "realtime/calls"))
        ..headers.addAll({
          "authorization": "Bearer $secret",
          "content-type": "application/sdp",
        })
        // As bytes: a string body has a charset added to its type.
        ..bodyBytes = utf8.encode(offer),
    );
    await _call.accept(await answer.stream.bytesToString());
    _call.messages.listen(
      _read,
      onError: (Object _) => dropped(),
      onDone: dropped,
      cancelOnError: true,
    );
  }

  /// `/realtime/calls` takes a transcription only by a secret made for one.
  Future<String> _secret() async {
    final made = await postJson(
      _client,
      under(_baseUrl, "realtime/client_secrets"),
      headers: _headers,
      body: {
        "session": {
          "type": "transcription",
          "audio": {
            "input": {
              "transcription": {"model": _model, "prompt": ?_context},
            },
          },
        },
      },
    );
    return made["value"];
  }

  void _read(String message) {
    if (closed) return;
    switch (liveMessage(message)) {
      case {
        "type": "conversation.item.input_audio_transcription.delta",
        "item_id": final String item,
        "delta": final String more,
      }:
        final said = _said[item] = "${_said[item] ?? ""}$more";
        report(VoiceHearing(said.trim()));
      case {
        "type": "conversation.item.input_audio_transcription.completed",
        "item_id": final String item,
        "transcript": final String said,
      }:
        report(VoiceEvent.settled(said));
        _heardOut(item);
      case {
        "type": "conversation.item.input_audio_transcription.failed",
        "item_id": final String item,
      }:
        logFailure("voice", "an utterance was not put into words");
        _heardOut(item);
      case {"type": "error", "error": final Map error}:
        logFailure("voice", "a live event was refused", error["code"]);
        // A commit is all it is sent: one of nothing said is refused.
        _answered();
    }
  }

  void _heardOut(String item) {
    _said.remove(item);
    _answered();
  }

  void _answered() {
    if (_owed > 0) _owed--;
    final finishing = _finishing?.isActive ?? false;
    if (!listening && !finishing && _owed == 0) report(const VoiceHeardOut());
  }

  @override
  void setMicrophone(bool on) {
    _finishing?.cancel();
    if (on) return _call.setMicrophone(true);
    _call.releaseMicrophone();
    _finishing = Timer(_underWay, () {
      _owed++;
      _call.send(jsonEncode({"type": "input_audio_buffer.commit"}));
    });
  }

  @override
  Future<void> release() {
    _finishing?.cancel();
    return _call.close();
  }
}
