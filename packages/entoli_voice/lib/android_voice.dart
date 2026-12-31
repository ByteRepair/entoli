import "dart:async";

import "package:entoli_core/model/formatting.dart" show nonBlank;
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/services.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/loudness.dart";
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_model_store.dart";

import "remote_speaker.dart";
import "on_device_voice.dart";
import "voice_strategies.dart";

/// Voice mode on Android: the device's own engines where their sentinel is
/// what was picked, and [OnDeviceVoice] where a downloaded model was; see "The
/// system engines" in AGENTS.md.
class AndroidVoice extends Voice {
  AndroidVoice(VoiceModelStore store, String cacheDir, ModelProcess process)
    : _downloaded = OnDeviceVoice(store, cacheDir, process);

  /// Used where a pick names a downloaded model.
  final OnDeviceVoice _downloaded;

  @override
  bool get hasEngineInstalls => true;

  @override
  Future<Set<VoiceEngine>> engines() => _downloaded.engines();

  @override
  Future<NativeVoiceEngines> systemEngines() => probeNativeEngines();

  /// What the synthesiser says it can speak; the recogniser is not asked,
  /// since naming its languages can bind a service that never answers.
  @override
  Future<List<VoiceLanguage>> systemLanguages() => nativeLanguages(
    timeout: const Duration(seconds: 5),
    failure: "the device would not say what it can speak",
  );

  @override
  Future<VoiceSession> start({
    Hearing? hearing,
    Speaking? speaking,
    int speaker = 0,
    String? language,
  }) async {
    Listener? listener;
    if (hearing case HearOnDevice(:final model) when model.isNative) {
      // Asked for even where nothing is about to listen: the grant is what
      // makes the microphone button work.
      (await openMicrophone()).dispose();
      listener = NativeSpeechRecognizer(language: language);
    } else if (hearing != null) {
      listener = await _downloaded.listener(hearing, language: language);
    }
    // `speaker` is the sherpa catalog's idea of which voice in a model file to
    // use, and the system synthesiser has no such thing; the voice is the
    // user's, set in the OS.
    return composeSession(listener, switch (speaking) {
      null => Future.value(),
      SpeakOnDevice(:final model) when model.isNative => Future.value(
        NativeTextToSpeech(language: language),
      ),
      SpeakOnDevice(:final model) => _downloaded.sherpaSpeaker(model, speaker),
      SpeakThrough(:final synthesize) => Future.value(
        RemoteSpeaker(synthesize),
      ),
    });
  }

  @override
  ({String recognition, String speech}) get nativePicks =>
      (recognition: nativeRecognition.id, speech: nativeSpeech.id);
}

/// The platform channel bridging the systems' engines to the
/// [Listener]/[Speaker] strategies; a platform with nothing answering throws.
const voiceChannel = MethodChannel("agent_chat/voice");

/// What the device's own engines are, by the probe both `VoiceChannel.kt` and
/// `VoiceChannel.swift` answer.
Future<NativeVoiceEngines> probeNativeEngines() async {
  try {
    final answer = await voiceChannel.invokeMapMethod<String, bool>("engines");
    if (answer == null) return NativeVoiceEngines.none;
    return NativeVoiceEngines(
      recognition: answer["recognition"] ?? false,
      speech: answer["speech"] ?? false,
    );
  } on MissingPluginException {
    // Nothing on the other end of the channel has neither engine, which is
    // what the answer would have said.
    return NativeVoiceEngines.none;
  } catch (e) {
    // Neither, for this launch: a pick naming one is passed by, not cleared.
    logFailure("voice", "could not ask for the system's engines", e);
    return NativeVoiceEngines.unanswered;
  }
}

/// The probe's languages, decoded — the same `[{tag, name}]` maps both native
/// channels answer.
Future<List<VoiceLanguage>> nativeLanguages({
  required Duration timeout,
  required String failure,
}) async {
  try {
    // An engine that never finishes answering would leave the picker spinning.
    final answer = await voiceChannel
        .invokeListMethod<Map<Object?, Object?>>("languages")
        .timeout(timeout);
    return [
      for (final language in answer ?? const <Map<Object?, Object?>>[])
        if (language["tag"] case final String tag when tag.isNotEmpty)
          VoiceLanguage(tag: tag, name: language["name"] as String? ?? tag),
    ];
  } catch (e) {
    voiceFailed("$failure: $e");
    return const [];
  }
}

/// Everything the channel says, as a broadcast stream; `setMethodCallHandler`
/// takes one handler, and both strategies listen on the one channel.
final Stream<MethodCall> nativeVoiceCalls = () {
  final calls = PlatformModelChannel(voiceChannel).calls;
  // The engine side's chatter on the one subject none of the strategies owns,
  // said through the module's own debug-only volume rule.
  calls
      .where((call) => call.method == "voiceDebug")
      .listen((call) => voiceLog(() => "channel: ${call.arguments}"));
  return calls.where((call) => call.method != "voiceDebug");
}();

/// Listening through the platform's own recognizer — Android's
/// `SpeechRecognizer`, iOS's on-device `SFSpeechRecognizer` — with no model
/// to load and no VAD on Android.
class NativeSpeechRecognizer extends MicrophoneListener {
  NativeSpeechRecognizer({this.language}) : super(LoudnessGate()) {
    _calls = nativeVoiceCalls.listen(_onCall);
  }

  /// The BCP-47 tag to hear in, or null for the device's own.
  final String? language;

  late final StreamSubscription<MethodCall> _calls;

  void _onCall(MethodCall call) {
    if (closed) return;
    switch (call.method) {
      case "heard":
        heard((call.arguments as String?) ?? "");
      case "heardOut":
        heardOut();
      case "rms":
        measured((call.arguments as num?)?.toDouble() ?? 0);
      case "recognitionError":
        fail(
          _told(
            call.arguments as String?,
            Phrase((tr) => tr.model.recognitionFailed),
          ),
        );
    }
  }

  @override
  Future<void> setListening(bool on, {bool finish = false}) async {
    if (closed || on == listening) return;
    asked(on);
    try {
      await voiceChannel.invokeMethod<String>("setRecognitionListening", {
        "on": on,
        "finish": finish,
        if (on) "language": language,
      });
    } on PlatformException catch (e) {
      // Only opening it is a failure worth the session: nothing that goes wrong
      // shutting a microphone leaves anyone unable to speak.
      if (on) {
        fail(_told(e.message, Phrase((tr) => tr.model.recognitionFailed)));
      }
    } on MissingPluginException {
      if (on) fail(Phrase((tr) => tr.model.noVoiceRecognitionHere));
    }
  }

  @override
  Future<void> dispose() async {
    closed = true;
    await _calls.cancel();
    try {
      await voiceChannel.invokeMethod<String>("stopRecognition");
    } catch (_) {}
    disposeParts();
  }
}

/// Speaking through the platform's synthesiser — Android's `TextToSpeech`,
/// iOS's `AVSpeechSynthesizer` — behind the shared contract; speech is held
/// until the engine says it is ready.
class NativeTextToSpeech implements Speaker {
  NativeTextToSpeech({this.language}) {
    _calls = nativeVoiceCalls.listen(_onCall);
    unawaited(_init());
  }

  /// The BCP-47 tag to speak in, or null for the device's own.
  final String? language;

  late final StreamSubscription<MethodCall> _calls;
  final _signals = StreamController<SpeechSignal>.broadcast();

  final _queue = <String>[];
  int _pending = 0;
  int _generation = 0;

  /// One utterance failing is not the engine failing; a run of them is.
  final _failures = SpeechFailures();

  /// Whether the engine's init callback has run; fatal from here on.
  bool _ready = false;
  bool _failed = false;
  Timer? _watchdog;
  bool _closed = false;

  Future<void> _init() async {
    if (_closed) return;
    // An engine that never answers would hold everything forever, so it is said
    // rather than waited for.
    _watchdog = Timer(const Duration(seconds: 5), () {
      if (!_ready) _fatal(Phrase((tr) => tr.model.speechDidNotStart));
    });
    try {
      await voiceChannel.invokeMethod<String>("initSpeech", {
        "language": language,
      });
    } on PlatformException catch (e) {
      _fatal(_told(e.message, Phrase((tr) => tr.model.speechFailed)));
    } on MissingPluginException {
      _fatal(Phrase((tr) => tr.model.noSpeechSynthesisHere));
    }
  }

  void _onCall(MethodCall call) {
    if (_closed || _failed) return;
    switch (call.method) {
      case "speechReady":
        if (_ready) return;
        _ready = true;
        _watchdog?.cancel();
        final queued = List.of(_queue);
        _queue.clear();
        for (final text in queued) {
          unawaited(_dispatch(text));
        }
      case "speechDone":
        // Named by the generation it was queued under, so one arriving after a
        // `stop` is not counted against the batch that replaced it.
        if ((call.arguments as int? ?? 0) != _generation) return;
        _failures.spoke();
        _pending--;
        if (_pending <= 0) {
          _pending = 0;
          _signals.add(const SpeechSilent());
        }
      case "speechUtteranceError":
        if ((call.arguments as int? ?? -1) != _generation) return;
        _utteranceDropped();
      case "speechError":
        _fatal(
          _told(
            call.arguments as String?,
            Phrase((tr) => tr.model.speechFailed),
          ),
        );
    }
  }

  /// The engine itself is gone: everything held or playing is dead.
  void _fatal(Phrase message) {
    if (_failed || _closed) return;
    _failed = true;
    _watchdog?.cancel();
    _queue.clear();
    _pending = 0;
    _signals.add(SpeechFailed(message));
  }

  /// See [SpeechFailures] for how many of these in a row is an engine rather
  /// than a sentence.
  void _utteranceDropped() {
    if (_pending > 0) _pending--;
    if (_failures.dropped()) {
      _fatal(Phrase((tr) => tr.model.speechPlaybackKeepsFailing));
    } else if (_pending == 0) {
      _signals.add(const SpeechSilent());
    }
  }

  Future<void> _dispatch(String text) async {
    _pending++;
    try {
      await voiceChannel.invokeMethod<String>("speak", {
        "text": text,
        "generation": _generation,
      });
    } catch (_) {
      // The engine never took the utterance — the same shape a
      // `speechUtteranceError` reports from the other side.
      _utteranceDropped();
    }
  }

  @override
  Stream<SpeechSignal> get signals => _signals.stream;

  @override
  Future<void> speak(String text) async {
    if (_closed || _failed || text.trim().isEmpty) return;
    if (!_ready) {
      _queue.add(text);
      return;
    }
    await _dispatch(text);
  }

  @override
  Future<void> stop() async {
    _generation++;
    _pending = 0;
    _failures.spoke();
    _queue.clear();
    try {
      await voiceChannel.invokeMethod<String>("stopSpeech");
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    _watchdog?.cancel();
    _queue.clear();
    await _calls.cancel();
    try {
      await voiceChannel.invokeMethod<String>("disposeSpeech");
    } catch (_) {}
    await _signals.close();
  }
}

/// [message], the platform's own, or [fallback] where it gave none.
Phrase _told(String? message, Phrase fallback) =>
    switch (nonBlank(message ?? "")) {
      final words? => Verbatim(words),
      null => fallback,
    };
