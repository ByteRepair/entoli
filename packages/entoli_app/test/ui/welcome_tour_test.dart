import "dart:async";
import "dart:io";

import "package:flutter/material.dart";
import "package:flutter/services.dart" show MethodChannel;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:path/path.dart" as p;
import "package:entoli_app/app/first_run.dart";
import "package:entoli_browser/entoli_browser.dart"
    show DesktopBrowser, WebViewBrowser;
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show CliProvider;
import "package:entoli_shell/entoli_shell.dart" show HostCliGuest;
import "package:entoli_core/model/agent_browser.dart"
    show AgentBrowser, EmbeddedBrowser, embeddedBrowserId;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/config.dart" show AppConfig;
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/import/import_data.dart";
import "package:entoli_core/model/import/import_source.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_core/model/model_registry.dart" show ModelCatalog;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/import/import_sources.dart";
import "package:entoli_app/ui/initial_setup_gate.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/settings/connect_model.dart";
import "package:entoli_app/ui/settings/import_page.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_app/ui/settings/welcome_page.dart";
import "package:entoli_app/ui/widgets/checkbox_card.dart";
import "package:entoli_tutorial/entoli_tutorial.dart" show TutorialGuide;
import "package:entoli_app/ui/settings/provider_page.dart"
    show KeyedProviderPage;
import "package:entoli_app/ui/settings/providers_editor.dart"
    show ProvidersEditorPage;

import "../fakes.dart";
import "../harness.dart";

/// The app as the shell opens it: the first run over it once it is up.
class _Shell extends ConsumerStatefulWidget {
  const _Shell();

  @override
  ConsumerState<_Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<_Shell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openFirstRun(context, ref);
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text("app"));
}

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  AppSettings settings() => app.container.read(appSettingsProvider);

  Finder button(String label) => find.widgetWithText(FilledButton, label);

  Finder back() => find.widgetWithText(TextButton, "Back");

  Finder checkbox() => find.byType(CheckboxListTile);

  /// [frames] until [done] holds, for a dialog whose spinner never settles.
  Future<void> pumpTill(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await frames(tester, 1);
    }
    expect(done(), isTrue);
  }

  bool inLicence() => find
      .descendant(
        of: find.byKey(const ValueKey("licence")),
        matching: checkbox(),
      )
      .evaluate()
      .isNotEmpty;

  group("the welcome tour", () {
    setUp(() {
      // The model page holds the tour until a model answers new chats, so
      // every walk starts with one downloaded.
      app = TestApp.create(
        localModels: {"tiny"},
        localRuntime: FakeLocalRuntime(),
      );
    });

    Future<void> next(WidgetTester tester, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        // On a desktop's first page the forward button says Skip while
        // nothing is ticked to import.
        final skip = button("Skip");
        final forward = skip.evaluate().isNotEmpty ? skip : button("Next");
        await tester.tap(forward);
        await tester.pumpAndSettle();
      }
    }

    Future<void> accept(WidgetTester tester) async {
      await tester.ensureVisible(checkbox());
      await tester.pumpAndSettle();
      await tester.tap(checkbox());
      await settleIo(tester);
    }

    testWidgets("walks forward and back through the pages", (tester) async {
      await app.pump(tester, const WelcomePage());

      expect(find.text("Welcome to Entoli"), findsOneWidget);
      // One point at a time under the name, not a list of them.
      expect(find.text("Connect and use all your providers"), findsOneWidget);
      expect(find.text("Truly private"), findsNothing);
      expect(find.byType(ListTile), findsNothing);
      expect(back(), findsNothing);

      // The points take turns.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text("Data and processing on your device"), findsOneWidget);
      expect(find.text("Connect and use all your providers"), findsNothing);

      await next(tester);
      expect(find.text("Connect a Model"), findsOneWidget);
      expect(find.text("4 models ready"), findsOneWidget);
      // A model answering new chats leaves nothing to pick.
      expect(find.text("Title LLM"), findsNothing);
      await tester.tap(back());
      await tester.pumpAndSettle();
      expect(find.text("Welcome to Entoli"), findsOneWidget);

      await next(tester, 2);
      expect(find.text("Check Its Work"), findsOneWidget);
      expect(button("Done"), findsOneWidget);
      expect(button("Next"), findsNothing);
    });

    testWidgets("the points cycle and wrap around", (tester) async {
      await app.pump(tester, const WelcomePage());
      for (final point in const [
        "Data and processing on your device",
        "Automate the boring parts of life",
        "Sync across devices",
        "Truly private",
        "Connect and use all your providers",
      ]) {
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text(point), findsOneWidget, reason: point);
      }
    });

    testWidgets(
      "a desktop's first page offers the import cards, Next opens the review",
      (tester) async {
        app.dispose();
        app = TestApp.create(
          localModels: {"tiny"},
          localRuntime: FakeLocalRuntime(),
          overrides: [
            importSourcesProvider.overrideWith(
              (ref) => [
                for (final tool in ImportTool.values)
                  _FakeSource(ref.watch(importContextProvider), tool),
              ],
            ),
          ],
        );
        await app.pump(tester, const WelcomePage());

        expect(
          find.text(
            "Entoli can import your data from the following providers:",
          ),
          findsOneWidget,
        );
        expect(find.byType(CheckboxCard), findsNWidgets(4));
        expect(
          tester
              .widgetList<ProviderLogoMark>(find.byType(ProviderLogoMark))
              .map((m) => m.logo),
          [
            ImportTool.claude.logo,
            ImportTool.codex.logo,
            ImportTool.t3code.logo,
            ImportTool.antigravity.logo,
          ],
        );

        // Nothing ticked: the button says Skip and walks to the model page.
        expect(button("Skip"), findsOneWidget);
        await tester.tap(button("Skip"));
        await tester.pumpAndSettle();
        expect(find.text("Connect a Model"), findsOneWidget);
        await tester.tap(back());
        await tester.pumpAndSettle();

        // Ticking one turns Skip into Next, which opens the import review.
        await tester.tap(find.text("Claude"));
        await tester.pump();
        expect(button("Next"), findsOneWidget);
        expect(button("Skip"), findsNothing);
        await tester.tap(button("Next"));
        await tester.pumpAndSettle();
        expect(find.byType(ImportPage), findsOneWidget);

        // Leaving the review without importing still walks the tour on to the
        // model page, so the forward button cannot dead-end; coming back
        // keeps the tick.
        final skipReview = find.widgetWithText(TextButton, "Skip");
        await tester.ensureVisible(skipReview);
        await tester.pumpAndSettle();
        await tester.tap(skipReview);
        await tester.pumpAndSettle();
        expect(find.byType(ImportPage), findsNothing);
        expect(find.text("Connect a Model"), findsOneWidget);
        await tester.tap(back());
        await tester.pumpAndSettle();
        expect(find.text("Welcome to Entoli"), findsOneWidget);
        expect(button("Next"), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets("a swipe walks too, and fades the page it leaves", (
      tester,
    ) async {
      await app.pump(tester, const WelcomePage());
      await tester.fling(find.byType(PageView), const Offset(-600, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text("Connect a Model"), findsOneWidget);
      final fade = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.text("Connect a Model"),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(fade.opacity, 1);
    });

    testWidgets("on a first launch it cannot be left but by Done", (
      tester,
    ) async {
      await app.pump(tester, const WelcomePage());
      expect(find.byType(BackButton), findsNothing);
      expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isFalse);
    });

    testWidgets("Done is held on the last page until the box is ticked", (
      tester,
    ) async {
      await app.pump(tester, const WelcomePage());
      await next(tester, 2);

      expect(
        find.textContaining("GNU AFFERO GENERAL PUBLIC LICENSE"),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(button("Done")).onPressed, isNull);
      await accept(tester);
      expect(tester.widget<FilledButton>(button("Done")).onPressed, isNotNull);
      // Ticking frees Done and nothing else: Done is what stores it.
      expect(settings().licenceAccepted, isFalse);
      expect(inLicence(), isFalse);

      await accept(tester);
      expect(tester.widget<FilledButton>(button("Done")).onPressed, isNull);
      expect(app.restart.restarts, 0);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets("the hint says to scroll until the box is reached", (
      tester,
    ) async {
      await app.pump(tester, const WelcomePage());
      await next(tester, 2);

      double hint() => tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.text("Scroll to the end to agree"),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity;
      expect(hint(), 1);
      await tester.drag(
        find.descendant(
          of: find.byKey(const ValueKey("licence")),
          matching: find.byType(Scrollable),
        ),
        const Offset(0, -100000),
      );
      await tester.pumpAndSettle();
      expect(hint(), 0);
    });

    /// What answers new chats, titles and the classifier, in that order.
    List<String?> answering() {
      final s = app.container.read(resolvedSettingsProvider);
      return [s.defaultProviderId, s.titleProviderId, s.classifierProviderId];
    }

    testWidgets("a signed-in service is added at once, and only once", (
      tester,
    ) async {
      await app.pump(tester, const WelcomePage());
      await next(tester);

      await tester.tap(find.text("ChatGPT"));
      await settleUntil(
        tester,
        () => settings().llmProviders.isNotEmpty,
        what: "the service being added",
      );
      expect(settings().llmProviders.map((p) => p.api), [LlmApi.codexCli]);
      final id = settings().llmProviders.single.id;
      expect(answering(), [id, id, id]);

      await tester.tap(find.text("ChatGPT"));
      await settleIo(tester, least: 10);
      expect(find.byType(AlertDialog), findsNothing);
      expect(settings().llmProviders.map((p) => p.id), [id]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets("a service is installed and signed in before it is added", (
      tester,
    ) async {
      final codex = FakeCli.codex(installed: false, signedIn: false);
      app.dispose();
      app = TestApp.create(
        clis: [FakeCli.claude(), codex],
        localModels: {"tiny"},
      );
      await app.pump(tester, const WelcomePage());
      await next(tester);

      await tester.tap(find.text("ChatGPT"));
      await pumpTill(tester, () => codex.processes.isNotEmpty);
      expect(codex.installs, 1);
      codex.processes.single
        ..complain("Open https://auth.openai.com/oauth/auth")
        ..complain("orize?client_id=x\nWaiting…");
      final open = find.text("Open it again");
      await pumpTill(tester, () => open.evaluate().isNotEmpty);
      // The program opened its page itself: a second tab is asked for.
      expect(app.linkOpener.signIns, isEmpty);
      await tester.tap(open);
      await tester.pump();
      expect(app.linkOpener.signIns, [
        Uri.parse("https://auth.openai.com/oauth/authorize?client_id=x"),
      ]);
      expect(settings().llmProviders, isEmpty);

      codex.finishSignIn();
      await pumpTill(tester, () => settings().llmProviders.isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(settings().llmProviders.map((p) => p.api), [LlmApi.codexCli]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets("a cancelled sign-in adds nothing and leaves nothing running", (
      tester,
    ) async {
      final claude = FakeCli.claude(signedIn: false);
      app.dispose();
      app = TestApp.create(
        clis: [claude, FakeCli.codex()],
        localModels: {"tiny"},
      );
      await app.pump(tester, const WelcomePage());
      await next(tester);

      await tester.tap(find.text("Claude"));
      await pumpTill(tester, () => claude.processes.isNotEmpty);
      await tester.tap(find.text("Cancel"));
      await settleIo(tester, least: 10);

      expect(find.byType(AlertDialog), findsNothing);
      expect(settings().llmProviders, isEmpty);
      await settleOn(
        tester,
        claude.processes.single.exitCode,
        what: "the exit",
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets("an API service opens its preset's page alone", (tester) async {
      CliProvider.platformGuest = null;
      addTearDown(() => CliProvider.platformGuest = const HostCliGuest());
      await app.pump(tester, const WelcomePage());
      await next(tester);

      // Nowhere to run a program: no service that is one is offered.
      expect(find.text("ChatGPT"), findsNothing);
      expect(find.text("Claude"), findsNothing);
      await tester.tap(find.text("Ollama Cloud"));
      await tester.pumpAndSettle();
      expect(find.byType(KeyedProviderPage), findsOneWidget);
      expect(find.byType(ProvidersEditorPage), findsNothing);
    });

    testWidgets("Next is held on the model page until a model is reachable", (
      tester,
    ) async {
      app.backend.modelList = const [];
      await app.pump(tester, const WelcomePage());
      await next(tester);

      expect(
        find.text(
          "Choose one you already have an account with, or download a free model.",
        ),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(button("Next")).onPressed, isNull);
      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text("Connect a Model"), findsOneWidget);

      app.backend.modelList = const [
        ModelOption(providerId: "anthropic", modelId: "claude-sonnet-4"),
      ];
      app.container.invalidate(availableModelsProvider);
      await settleIo(tester);
      expect(find.text("1 model ready"), findsOneWidget);
      expect(tester.widget<FilledButton>(button("Next")).onPressed, isNotNull);
    });

    testWidgets("Next is held until a model answers new chats", (tester) async {
      app.dispose();
      app = TestApp.create();
      app.seedProviders([
        bareProvider("anthropic"),
        bareProvider("ollama-cloud", models: ["llama-3"]),
      ]);
      useWindow(tester, const Size(800, 1400));
      await app.pump(tester, const WelcomePage());
      await next(tester);

      expect(find.text("4 models ready"), findsOneWidget);
      expect(tester.widget<FilledButton>(button("Next")).onPressed, isNull);
      await scrollTo(tester, find.text("Title LLM"));
      await openPickerFor(tester);
      await tester.tap(find.textContaining("llama-3").last);
      await settleIo(tester, least: 3);
      expect(tester.widget<FilledButton>(button("Next")).onPressed, isNotNull);
    });

    group("replayed from Settings", () {
      Future<void> replay(WidgetTester tester) async {
        await app.pump(tester, const SizedBox());
        unawaited(
          Navigator.of(tester.element(find.byType(SizedBox))).push(
            MaterialPageRoute<void>(
              builder: (_) => const SettingsPage(
                initialCategory: SettingsCategory.welcome,
                focus: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text("Take the Welcome Tour"));
        await tester.pumpAndSettle();
        await next(tester, 2);
      }

      testWidgets("a replay keeps the tick, and can be left", (tester) async {
        await io(
          tester,
          () => app.container
              .read(appSettingsProvider.notifier)
              .setLicenceAccepted(true),
        );
        await replay(tester);

        expect(tester.widget<CheckboxListTile>(checkbox()).value, isTrue);
        expect(inLicence(), isFalse);
        expect(find.byType(BackButton), findsOneWidget);
      });

      testWidgets("unticking there restarts, asked first", (tester) async {
        await io(
          tester,
          () => app.container
              .read(appSettingsProvider.notifier)
              .setLicenceAccepted(true),
        );
        await replay(tester);

        await tester.tap(checkbox());
        await tester.pumpAndSettle();
        expect(
          find.text("By unticking, the app will restart."),
          findsOneWidget,
        );
        await tester.tap(find.text("Cancel"));
        await tester.pumpAndSettle();
        expect(settings().licenceAccepted, isTrue);

        await tester.tap(checkbox());
        await tester.pumpAndSettle();
        await tester.tap(find.text("Restart"));
        await settleIo(tester);
        expect(settings().licenceAccepted, isFalse);
        expect(app.restart.restarts, 1);
      });

      testWidgets("Done opens the welcome chat and leaves", (tester) async {
        await replay(tester);
        await accept(tester);
        await tester.tap(button("Done"));
        await settleUntil(
          tester,
          () => find.byType(WelcomeTour).evaluate().isEmpty,
          what: "the tour leaving",
        );

        expect(find.byType(SettingsPage), findsNothing);
        expect(settings().licenceAccepted, isTrue);
        expect(settings().providerSet, isTrue);
        final id = app.container.read(selectedChatIdProvider);
        final chat = await io(tester, () => app.repo.openChat(id!));
        expect(chat.state.title, "Welcome to Entoli");
        expect(
          [for (final m in chat.messages) m.role],
          [MessageRole.user, MessageRole.assistant],
        );
        expect(chat.messages.first.plainText, "/entoli-welcome-party");
        expect(chat.messages.last.plainText, contains("What's your name?"));
        await settleUntil(
          tester,
          () => find.byType(TutorialGuide).evaluate().isNotEmpty,
          what: "the tutorial",
        );
      });

      testWidgets(
        "finishing the tour opens the tutorial over the welcome chat",
        (tester) async {
          await app.pump(tester, const _Shell());
          await next(tester, 2);
          await accept(tester);
          await tester.tap(button("Done"));
          await settleUntil(
            tester,
            () => find.byType(WelcomeTour).evaluate().isEmpty,
            what: "the tour leaving",
          );
          await settleUntil(
            tester,
            () => find.byType(TutorialGuide).evaluate().isNotEmpty,
            what: "the tutorial",
          );

          expect(settings().licenceAccepted, isTrue);
          expect(settings().tutorialFinished, isFalse);
          final id = app.container.read(selectedChatIdProvider);
          final chat = await io(tester, () => app.repo.openChat(id!));
          expect(chat.state.title, "Welcome to Entoli");

          await tester.tap(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, "Skip"));
          await settleUntil(
            tester,
            () => find.byType(TutorialGuide).evaluate().isEmpty,
            what: "the tutorial leaving",
          );
          expect(settings().tutorialFinished, isTrue);
        },
      );
    });
  });

  group("the first run", () {
    testWidgets("an unseen tour opens over the app", (tester) async {
      app = TestApp.create();
      await app.pump(tester, const _Shell());
      expect(find.byType(WelcomePage), findsOneWidget);
    });

    testWidgets("a seen tour does not", (tester) async {
      app = TestApp.create();
      await io(
        tester,
        () => app.seedSettings(
          AppSettings(licenceAccepted: true, tutorialFinished: true),
        ),
      );
      await app.pump(tester, const _Shell());
      expect(find.byType(WelcomePage), findsNothing);
      expect(find.text("app"), findsOneWidget);
    });

    testWidgets("a seen tour with no provider set asks for one", (
      tester,
    ) async {
      app = TestApp.create();
      await io(
        tester,
        () => app.seedSettings(
          AppSettings(
            licenceAccepted: true,
            providerSet: false,
            tutorialFinished: true,
          ),
        ),
      );
      await app.pump(tester, const _Shell());
      expect(find.byType(ConnectModelPage), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);
      expect(tester.widget<FilledButton>(button("Done")).onPressed, isNull);

      await io(
        tester,
        () => app.container.read(appSettingsProvider.notifier).putAll({
          SettingKeys.llmProviders: [
            bareProvider("anthropic", models: ["claude-sonnet"]),
          ],
          SettingKeys.defaultProviderId: "anthropic",
          SettingKeys.defaultModelId: "claude-sonnet",
        }),
      );
      await tester.pumpAndSettle();
      await tester.tap(button("Done"));
      // A second tap leaves the app itself alone.
      await tester.tap(button("Done"));
      await settleUntil(
        tester,
        () => find.byType(ConnectModelPage).evaluate().isEmpty,
        what: "the page leaving",
      );
      expect(find.text("app"), findsOneWidget);
      expect(settings().providerSet, isTrue);
    });

    testWidgets("a Linux this device no longer runs is replaced", (
      tester,
    ) async {
      app = TestApp.create(linuxHost: const EmulatedLinux());
      await io(
        tester,
        () => app.seedSettings(
          AppSettings(
            licenceAccepted: true,
            rootfsId: "alpine",
            tutorialFinished: true,
          ),
        ),
      );
      await app.pump(tester, const _Shell(), settle: false);
      await settleUntil(
        tester,
        () => settings().rootfsId == "alpine-arm64",
        what: "the new Linux",
      );
      await settleUntil(
        tester,
        () => find.byType(SetupPage).evaluate().isEmpty,
        what: "the app",
      );
      expect(find.byType(ConnectModelPage), findsNothing);
    });

    testWidgets("a phone installs Alpine and picks it before the tour", (
      tester,
    ) async {
      app = TestApp.create(linuxHost: const ProotLinux("arm64-v8a"));
      app.rootfs.installing = Completer();
      await app.pump(tester, const _Shell(), settle: false);
      await tester.pump();
      await tester.pump();

      expect(find.text("Initial Setup"), findsOneWidget);
      expect(find.byType(PopScope), findsOneWidget);
      expect(find.byType(WelcomePage), findsNothing);

      app.rootfs.installing!.complete();
      await settleUntil(
        tester,
        () => find.byType(WelcomePage).evaluate().isNotEmpty,
        what: "the tour",
      );
      expect(settings().rootfsId, "alpine");
      expect(find.byType(SetupPage), findsNothing);
    });

    testWidgets("one already installed is only picked", (tester) async {
      app = TestApp.create(
        linuxHost: const ProotLinux("arm64-v8a"),
        linuxes: {"alpine"},
      );
      await app.pump(tester, const _Shell(), settle: false);
      await settleUntil(
        tester,
        () => find.byType(WelcomePage).evaluate().isNotEmpty,
        what: "the tour",
      );
      expect(settings().rootfsId, "alpine");
    });

    testWidgets("a failure offers Retry, and Skip goes on to the tour", (
      tester,
    ) async {
      app = TestApp.create(linuxHost: const ProotLinux("arm64-v8a"));
      app.rootfs.failNext = Exception("offline");
      await app.pump(tester, const _Shell(), settle: false);
      await settleUntil(
        tester,
        () => find.text("Retry").evaluate().isNotEmpty,
        what: "the failure",
      );
      expect(find.textContaining("Could not install"), findsOneWidget);
      expect(find.textContaining("Settings > Terminal"), findsOneWidget);

      await tester.tap(find.text("Skip"));
      await settleUntil(
        tester,
        () => find.byType(WelcomePage).evaluate().isNotEmpty,
        what: "the tour",
      );
      expect(settings().rootfsId, isNull);
    });

    testWidgets("a desktop installs Helium and picks it before the tour", (
      tester,
    ) async {
      final helium = FakeHelium()..installing = Completer();
      app = TestApp.create(browser: (config) => _cdp(config, helium));
      await app.pump(tester, const _Shell(), settle: false);
      await pumpUntil(tester, find.text("Setting up the embedded browser."));

      helium.installing!.complete();
      await settleUntil(
        tester,
        () => find.byType(WelcomePage).evaluate().isNotEmpty,
        what: "the tour",
      );
      expect(settings().agentBrowser, embeddedBrowserId);
      // The pick's write landed before the test's directory goes.
      await settleUntil(
        tester,
        () =>
            File(app.config.settingsFile).existsSync() &&
            !File("${app.config.settingsFile}.writing").existsSync(),
      );
    });

    test("the plan's policy says how the bar counts", () {
      const half = DownloadProgress(received: 50, total: 100);
      const unpacking = DownloadProgress(
        received: 0,
        total: 0,
        unpacking: true,
      );
      const step = HeliumSetup();
      expect(const StepProgress().fraction(step, 1, 2, half), 0.5);
      expect(const StepProgress().fraction(step, 1, 2, unpacking), isNull);
      const plan = PlanProgress(unpackShare: 0.5);
      expect(plan.fraction(step, 1, 2, half), 0.625);
      expect(plan.fraction(step, 1, 2, unpacking), 0.75);
      expect(plan.fraction(step, 0, 2, null), 0);
    });

    test("a phone's plan is the model catalog, then its Alpine", () {
      app = TestApp.create(linuxHost: const ProotLinux("arm64-v8a"));
      final plan = app.container.read(setupPlanProvider);
      expect(plan.steps, [isA<ModelCatalogSetup>(), isA<AlpineSetup>()]);
      expect(
        [for (final step in plan.steps) step.subtitle.english],
        ["Downloading model catalog.", "Setting up the terminal environment."],
      );
    });

    test("a phone whose agent browses in its own WebView installs no "
        "browser", () {
      app = TestApp.create(
        linuxHost: const ProotLinux("arm64-v8a"),
        browser: (config) => _cdp(
          config,
          FakeHelium(),
          webViews: const MethodChannel("test/browser"),
        ),
      );
      final plan = app.container.read(setupPlanProvider);
      expect(plan.steps, [isA<ModelCatalogSetup>(), isA<AlpineSetup>()]);
      expect(plan.progress, isA<StepProgress>());
    });

    test("a desktop's plan is the model catalog, then Helium", () {
      app = TestApp.create(browser: (config) => _cdp(config, FakeHelium()));
      final plan = app.container.read(setupPlanProvider);
      expect(plan.steps, [isA<ModelCatalogSetup>(), isA<HeliumSetup>()]);
      expect(plan.progress, isA<PlanProgress>());
    });

    test("an app's own sources run in the order it lists them", () {
      app = TestApp.create(
        setupSources: const [_RequiredSource(), ...builtInSetupSources],
      );
      final plan = app.container.read(setupPlanProvider);
      expect(plan.steps, [isA<_RequiredCatalog>(), isA<ModelCatalogSetup>()]);
    });

    testWidgets("a step the app cannot go without offers Retry alone", (
      tester,
    ) async {
      app = TestApp.create(
        modelCatalogCached: false,
        setupSources: const [_RequiredSource()],
      );
      await app.pump(tester, const _Shell(), settle: false);
      await settleUntil(
        tester,
        () => find.text("Retry").evaluate().isNotEmpty,
        what: "the failure",
      );
      expect(find.text("models.dev did not send it."), findsOneWidget);
      expect(find.text("Skip"), findsNothing);
      expect(find.textContaining("Skipped"), findsNothing);
      app.container.read(firstRunSetupProvider.notifier).skip();

      await tester.tap(find.text("Retry"));
      await settleUntil(
        tester,
        () => find.text("Retry").evaluate().isNotEmpty,
        what: "the second failure",
      );
      expect(find.byType(WelcomePage), findsNothing);
    });

    testWidgets("a first launch with no catalog fetches it before the tour", (
      tester,
    ) async {
      app = TestApp.create(
        modelCatalogCached: false,
        modelsDev: MockClient(
          (_) async => http.Response('{"acme":{"models":{}}}', 200),
        ),
      );
      await app.pump(tester, const _Shell(), settle: false);
      await settleUntil(
        tester,
        () => find.byType(WelcomePage).evaluate().isNotEmpty,
        what: "the tour",
      );
      expect(ModelCatalog.current.fetched, isNotNull);
    });

    testWidgets(
      "a later launch whose catalog has gone fetches it, then the app",
      (tester) async {
        final answer = Completer<http.Response>();
        app = TestApp.create(
          modelCatalogCached: false,
          modelsDev: MockClient((_) => answer.future),
        );
        await io(
          tester,
          () => app.seedSettings(
            AppSettings(licenceAccepted: true, tutorialFinished: true),
          ),
        );
        await app.pump(tester, const _Shell(), settle: false);
        await pumpUntil(tester, find.textContaining("the model catalog"));
        answer.complete(http.Response('{"acme":{"models":{}}}', 200));
        await settleUntil(
          tester,
          () => find.byType(SetupPage).evaluate().isEmpty,
          what: "the app",
        );
        expect(find.byType(WelcomePage), findsNothing);
        expect(ModelCatalog.current.fetched, isNotNull);
      },
    );

    testWidgets("after the tour only the catalog runs again", (tester) async {
      app = TestApp.create(
        linuxHost: const ProotLinux("arm64-v8a"),
        modelCatalogCached: false,
      );
      await io(
        tester,
        () => app.seedSettings(
          AppSettings(licenceAccepted: true, tutorialFinished: true),
        ),
      );
      final plan = app.container.read(setupPlanProvider);
      expect(plan.steps.single, isA<ModelCatalogSetup>());
    });

    testWidgets("a page opened with every step already done leaves", (
      tester,
    ) async {
      app = TestApp.create();
      await app.pump(tester, const Scaffold(body: Text("app")));
      final context = tester.element(find.text("app"));
      unawaited(
        Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SetupPage())),
      );
      await settleUntil(
        tester,
        () => find.byType(SetupPage).evaluate().isEmpty,
        what: "the page leaving",
      );
      expect(find.text("app"), findsOneWidget);
    });

    testWidgets("a catalog that cannot be fetched can be skipped", (
      tester,
    ) async {
      app = TestApp.create(modelCatalogCached: false);
      await app.pump(tester, const _Shell(), settle: false);
      await settleUntil(
        tester,
        () => find.text("Retry").evaluate().isNotEmpty,
        what: "the failure",
      );
      expect(find.text("models.dev did not send it."), findsOneWidget);
      expect(find.textContaining("fetched again on the next"), findsOneWidget);

      await tester.tap(find.text("Skip"));
      await settleUntil(
        tester,
        () => find.byType(WelcomePage).evaluate().isNotEmpty,
        what: "the tour",
      );
    });
  });
}

/// One import source that finds one conversation to import.
class _FakeSource extends ImportSource {
  _FakeSource(super.context, this.tool);

  @override
  final ImportTool tool;

  @override
  Future<ImportData> read() async =>
      ImportData(tool: tool, root: "/root")
        ..conversations.add(
          const ImportedConversation(
            sourceId: "s1",
            title: "Chat",
            messages: [ImportedMessage(fromUser: true, text: "Hi")],
          ),
        );
}

/// Helium's download, finishing when [installing] does.
class FakeHelium implements EmbeddedBrowser {
  @override
  String? installedVersion;
  Completer<void>? installing;
  var installs = 0;

  @override
  String? get executable => installedVersion == null ? null : "/helium";

  @override
  Future<String> latestVersion() async => "1";

  @override
  Stream<DownloadProgress> install() async* {
    installs++;
    yield const DownloadProgress(received: 0, total: 100);
    await installing?.future;
    installedVersion = "1";
  }

  @override
  Future<void> remove() async => installedVersion = null;
}

/// The model catalog as a step the app cannot go without.
class _RequiredCatalog extends ModelCatalogSetup {
  const _RequiredCatalog();

  @override
  Phrase? get whenSkipped => null;
}

class _RequiredSource extends SetupSource {
  const _RequiredSource();

  @override
  Iterable<SetupStep> stepsFor(Ref ref) => const [_RequiredCatalog()];
}

/// The agent's browser as the app launches it, or in its own WebView where
/// [webViews] is given.
AgentBrowser _cdp(
  AppConfig config,
  EmbeddedBrowser embedded, {
  MethodChannel? webViews,
}) {
  String? picked() =>
      settingsIn(config).appAt(SettingsOrigin.here).agentBrowser;
  if (webViews != null) {
    return WebViewBrowser(
      picked: picked,
      embedded: embedded,
      webViews: webViews,
    );
  }
  return DesktopBrowser(
    browserDir: p.join(config.dataDir, "browser"),
    picked: picked,
    visible: () => false,
    environment: () => const {},
    embedded: embedded,
  );
}
