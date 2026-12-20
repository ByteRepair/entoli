import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";

import "../voice/voice_prompt.dart";

/// A desktop action waiting to be allowed.
final class ActionPrompt extends VoicePrompt {
  const ActionPrompt(this.id, this._request, this._settle);

  @override
  final String id;
  final CephalonRequest _request;
  final void Function(bool allow) _settle;

  @override
  String get asks => liveDesktopAction(
    _request.command,
    on: _request.on,
    realPointer: _request.realPointer,
  );

  @override
  List<String> get answers => const ["allow", "deny"];

  @override
  PromptStep? choose(String answer, {required String heard}) =>
      switch (answer.trim().toLowerCase()) {
        "allow" => Settled(livePromptAllowed, () async => _settle(true)),
        "deny" => Settled(livePromptDenied, () async => _settle(false)),
        _ => null,
      };
}
