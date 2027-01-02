import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/llm_provider.dart";

import "../../data/builtin/llm/providers/presets.dart";
import "../downloads/downloads.dart" show DownloadState;
import "../../providers.dart";
import "../downloads/cli_downloads.dart";

/// A new entry given up on: its folders under every program go, and any
/// sign-in made in them, since its form may have been switched to another
/// program first; and [preset]'s account, where it has one.
Future<void> forgetNewEntry(
  List<CliProvider> programs,
  String id, {
  required LlmProvider? preset,
}) async {
  final accounts = <AccountProvider>[
    ...programs,
    if (preset case final AccountProvider account when account is! CliProvider)
      account,
  ];
  for (final account in accounts) {
    await account.withConfig(account.config.copyWith(id: id)).forget();
  }
}

/// Connects [service], signed in by [signIn] where it is not yet, and added
/// once it is; where an entry for it is already configured, that one adopted
/// rather than a second added.
Future<void> connectAccount(
  T Function<T>(ProviderListenable<T> provider) read,
  AccountProvider service, {
  required Future<bool> Function(LlmProviderConfig config) signIn,
}) async {
  final notifier = read(appSettingsProvider.notifier);
  final settings = read(appSettingsProvider);
  final existing = settings.llmProviders
      .where(
        (p) =>
            p.command == null &&
            providerOf(p).runtimeType == service.runtimeType,
      )
      .firstOrNull;
  // A new entry's id first: its account is kept by it.
  final config =
      existing ??
      service.config.copyWith(
        id: const Uuid().v4(),
        name: freeProviderName(
          service.config.displayName,
          settings.providerNameTaken,
        ),
      );
  if (!await signIn(config)) {
    if (existing == null) await service.withConfig(config).forget();
    return;
  }
  await notifier.upsertProvider(config, adopt: true);
}

/// Where a provider's account stands, and where a sign-in into it has got.
sealed class AccountStage {
  const AccountStage();

  /// Whether a sign-in is under way or has failed: while it is, the dialog
  /// shows its steps.
  bool get signingIn => false;
}

final class AccountChecking extends AccountStage {
  const AccountChecking();
}

final class AccountSignedIn extends AccountStage {
  const AccountSignedIn();
}

/// Also where a CLI's program is not there to ask, signing in being what
/// installs it.
final class AccountSignedOut extends AccountStage {
  const AccountSignedOut();
}

final class AccountInstalling extends AccountStage {
  const AccountInstalling(this.progress);

  final DownloadProgress? progress;

  @override
  bool get signingIn => true;
}

/// The sign-in is started and has not named a page yet.
final class AccountStarting extends AccountStage {
  const AccountStarting();

  @override
  bool get signingIn => true;
}

/// Waiting on the user at [page], where a code the page shows may be pasted
/// back.
final class AccountWaiting extends AccountStage {
  const AccountWaiting(this.page);

  final SignInPage page;

  @override
  bool get signingIn => true;
}

/// The page is done with, and whether the sign-in took is being asked.
final class AccountFinishing extends AccountStage {
  const AccountFinishing();

  @override
  bool get signingIn => true;
}

final class AccountFailed extends AccountStage {
  const AccountFailed(this.reason);

  final Phrase? reason;

  @override
  bool get signingIn => true;
}

/// [config]'s account: whether it is signed in, and a sign-in run through to
/// the end — a CLI's program installed where Entoli has no copy, the sign-in
/// started, its page named, a code pasted back.
class ProviderAccount extends ChangeNotifier {
  ProviderAccount(this._container, LlmProviderConfig config)
    : provider = accountOf(_container.read(cliProgramsProvider), config)!;

  final ProviderContainer _container;
  final AccountProvider provider;

  AccountStage _stage = const AccountChecking();
  AccountStage get stage => _stage;

  /// What the account is called: "Claude", "ChatGPT".
  String get plan => provider.planName;

  String get _name => provider.config.displayName;

  AccountSignIn? _signIn;

  /// Bumped by each run, by [cancel] and by [dispose], so a run overtaken
  /// stops moving the stage.
  var _run = 0;
  var _disposed = false;

  /// A CLI whose program Entoli has no copy of yet.
  CliProvider? get _uninstalled => switch (provider) {
    final CliProvider cli when !cli.installed => cli,
    _ => null,
  };

  void _show(int run, AccountStage stage) {
    // A cancel's check can outlive the account.
    if (run != _run || _disposed) return;
    _stage = stage;
    notifyListeners();
  }

  Future<void> check() async {
    final run = ++_run;
    _show(run, const AccountChecking());
    var signedIn = false;
    try {
      signedIn = _uninstalled == null && await provider.signedIn();
    } catch (e) {
      logFailure("account", "asking $_name its sign-in", e);
    }
    _show(run, signedIn ? const AccountSignedIn() : const AccountSignedOut());
  }

  /// Installs a CLI's program where needed and signs it in; where [again],
  /// out of its account first, so the sign-in is a new one rather than the
  /// provider saying it already is.
  Future<bool> signIn({bool again = false}) async {
    final run = ++_run;
    try {
      if (again) {
        _show(run, const AccountChecking());
        try {
          await provider.signOut();
        } catch (e) {
          logFailure("account", "signing $_name out", e);
        }
      }
      if (_uninstalled case final cli?) await _install(run, cli);
      if (run != _run) return false;
      _show(run, const AccountChecking());
      if (await provider.signedIn()) {
        _show(run, const AccountSignedIn());
        return run == _run;
      }
      if (run != _run) return false;
      _show(run, const AccountStarting());
      final signIn = _signIn = await provider.startSignIn();
      if (run != _run) {
        unawaited(signIn.cancel());
        return false;
      }
      // The page may be named again, a better one: the one a program asked
      // to open, which signs in with no code to paste.
      void named() {
        if (signIn.page.value case final page?) {
          _show(run, AccountWaiting(page));
        }
      }

      named();
      signIn.page.addListener(named);
      final work = _container.read(backgroundWorkProvider);
      unawaited(work.signingIn(plan));
      final stops = work.stopRequests
          .where((job) => job == BackgroundJob.signIn)
          .listen((_) => unawaited(cancel()));
      unawaited(
        signIn.pageDone.then((ok) {
          unawaited(_container.read(signInPagesProvider).close());
          if (ok) _show(run, const AccountFinishing());
        }),
      );
      final bool done;
      try {
        done = await signIn.result;
      } finally {
        signIn.page.removeListener(named);
        unawaited(stops.cancel());
        unawaited(work.signingIn(null));
        if (_signIn == signIn) _signIn = null;
      }
      _show(
        run,
        done ? const AccountSignedIn() : AccountFailed(signIn.failure),
      );
      return done && run == _run;
    } catch (e) {
      logFailure("account", "connecting $_name failed", e);
      _show(run, AccountFailed(Verbatim("$e")));
      return false;
    }
  }

  /// A code the page showed, for a sign-in that asks for one to be pasted.
  void answer(String code) => _signIn?.answer(code);

  /// A program is stopped behind this rather than before it returns: one
  /// that does not take its SIGTERM is given seconds more.
  Future<void> cancel() async {
    _run++;
    if (_signIn case final signIn?) unawaited(signIn.cancel());
    _signIn = null;
    if ((_stage, provider) case (AccountInstalling(), final CliProvider cli)) {
      _container.read(cliDownloadsProvider.notifier).cancel(cli.workFolder);
    }
    await check();
  }

  /// Through the shared downloads, so two sign-ins never fetch the program
  /// twice, and done once it is on disk.
  Future<void> _install(int run, CliProvider cli) async {
    final id = cli.workFolder;
    final done = Completer<void>();
    void landed(DownloadState state) {
      if (done.isCompleted) return;
      _show(run, AccountInstalling(state.active[id]));
      final failure = state.failures[id];
      if (failure != null) {
        done.completeError(failure);
      } else if (!state.active.containsKey(id)) {
        // Cancelled, or nothing this device could fetch, end it too.
        cli.installed
            ? done.complete()
            : done.completeError("${cli.config.displayName} was not installed");
      }
    }

    final sub = _container.listen<DownloadState>(
      cliDownloadsProvider,
      (_, state) => landed(state),
    );
    _show(run, const AccountInstalling(null));
    _container.read(cliDownloadsProvider.notifier).install(cli);
    landed(_container.read(cliDownloadsProvider));
    try {
      await done.future;
    } finally {
      sub.close();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _run++;
    if (_signIn case final signIn?) unawaited(signIn.cancel());
    super.dispose();
  }
}
