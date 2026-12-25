/// Entoli as a package: everything but its entry points, which are the root
/// package's. See "The app package" in AGENTS.md.
library;

import "package:entoli_core/view/fonts.dart";
import "package:entoli_core/view/widgets/provider_logo.dart"
    show registerProviderMarkNotice;
import "package:entoli_shell/entoli_shell.dart"
    show TerminalEnvironment, builtInTerminals;
import "package:entoli_voice/entoli_voice.dart"
    show registerVoice, sherpaWorkers;
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/misc.dart" show Override;
import "package:http/http.dart" as http;

import "app/first_run.dart"
    show SetupSource, builtInSetupSources, setupSourcesProvider;
import "app_root.dart";
import "core/binding.dart";
import "data/local/mlx_engine.dart" show mlxChannel;
import "data/model_host/model_host_server.dart";
import "data/prompts/bundled_skills.dart";
import "data/tls.dart";
import "ui/app_licence.dart" show registerAppLicence;
import "ui/bot_avatar/licence.dart";

/// The app, started from the root's `main.dart`.
class EntoliApp {
  const EntoliApp();

  /// Providers an app built on this package binds in place of Entoli's, in
  /// every session it starts; setup sources go through [setupSources] instead.
  @protected
  List<Override> get overrides => const [];

  /// Where commands can run, in order: the first that runs on this device is
  /// the one its sessions use.
  @protected
  List<TerminalEnvironment> get terminals => builtInTerminals;

  /// What a launch sets up before the app is used, in order.
  @protected
  List<SetupSource> get setupSources => builtInSetupSources;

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
    registerProviderMarkNotice();
    registerBotAvatarLicence();
    registerBundledSkillLicences();
    registerAppLicence();
    registerVoice();
    // Built here rather than by [AppRoot], so the platform's splash covers the
    // first read of the data directory instead of a blank frame.
    final relaunch = AppRelaunch();
    runApp(
      AppRoot(
        session: await AppSession.start(
          relaunch,
          overrides: [
            setupSourcesProvider.overrideWithValue(setupSources),
            ...overrides,
          ],
          terminals: terminals,
        ),
        relaunch: relaunch,
      ),
    );
  }
}
