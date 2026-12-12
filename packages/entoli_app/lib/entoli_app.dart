/// Entoli as a package: everything an app is but its entry points, which
/// belong to the app that ships it. See "The app package" in AGENTS.md.
library;

import "package:entoli_core/view/fonts.dart";
import "package:entoli_voice/entoli_voice.dart"
    show registerVoice, sherpaWorkers;
import "package:flutter/widgets.dart";
import "package:http/http.dart" as http;

import "app_root.dart";
import "core/binding.dart";
import "data/local/mlx_engine.dart" show mlxChannel;
import "data/model_host/model_host_server.dart";
import "data/prompts/bundled_skills.dart";
import "data/tls.dart";
import "ui/app_licence.dart" show registerAppLicence;
import "ui/bot_avatar/licence.dart";

/// The app, started from an app's `main.dart`. The app that ships it brings
/// what a package cannot: a `modelHostMain` entry point in its root library
/// that calls [runModelHost], runners that answer the `agent_chat/*` channels,
/// and an `assets/version.json` of its own, which About reads.
final class EntoliApp {
  const EntoliApp();

  /// Runs the app under [tlsClient], so every `http.Client()` in the core is
  /// the one with the bundled trust behind the system's.
  void run() => http.runWithClient(_start, tlsClient);

  /// The model host: the app's own executable launched again as
  /// `entoli-models`, running the on-device models for the app that started
  /// it and nothing else.
  void runModelHost(List<String> arguments) => ModelHostServer.run(
    arguments,
    channels: [mlxChannel],
    workers: sherpaWorkers,
  );

  Future<void> _start() async {
    EntoliBinding();
    registerBundledFontLicences();
    registerBotAvatarLicence();
    registerBundledSkillLicences();
    registerAppLicence();
    registerVoice();
    // Built here rather than by the root, so the platform's splash covers the
    // first read of the data directory instead of a blank frame.
    final relaunch = AppRelaunch();
    runApp(
      AppRoot(session: await AppSession.start(relaunch), relaunch: relaunch),
    );
  }
}
