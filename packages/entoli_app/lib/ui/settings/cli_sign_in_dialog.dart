import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show copyToClipboard;

import "../../app/settings/cli_account.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../widgets/disclosure.dart";

/// [CliSignInDialog] over an account of [config]'s own, which goes with the
/// dialog. True once the program says it is signed in.
Future<bool> showCliSignIn(
  BuildContext context,
  LlmProviderConfig config, {
  bool again = false,
}) async {
  final account = CliAccount(
    ProviderScope.containerOf(context, listen: false),
    config,
  );
  try {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => CliSignInDialog(account: account, again: again),
        ) ??
        false;
  } finally {
    account.dispose();
  }
}

/// Installs [account]'s program where Entoli has no copy of it, asks it
/// whether it is signed in, and where it is not, runs its sign-in — out of
/// its account first where [again]. The page to sign in on opens without
/// being asked for: by the program where it can, by the app where it cannot.
/// Pops true once the program says it is signed in, false when cancelled.
class CliSignInDialog extends ConsumerStatefulWidget {
  const CliSignInDialog({super.key, required this.account, this.again = false});

  final CliAccount account;
  final bool again;

  @override
  ConsumerState<CliSignInDialog> createState() => _CliSignInDialogState();
}

class _CliSignInDialogState extends ConsumerState<CliSignInDialog> {
  final _code = TextEditingController();

  /// Whether the app has opened the page, and whether nothing took it.
  var _opened = false;
  var _refused = false;
  var _trouble = false;
  late final AppLifecycleListener _lifecycle;

  CliAccount get _account => widget.account;
  String get _title => context.tr.models.signInToPlan(plan: _account.plan);

  @override
  void initState() {
    super.initState();
    _account.addListener(_openOnce);
    _lifecycle = AppLifecycleListener(onResume: _openOnce);
    // After the first frame: starting a download is a provider write, which
    // may not happen while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  @override
  void dispose() {
    _account.removeListener(_openOnce);
    _lifecycle.dispose();
    _code.dispose();
    super.dispose();
  }

  /// A cancelled run returns false, so only a sign-in that landed pops here.
  Future<void> _run() async {
    _code.clear();
    setState(() => _opened = _refused = _trouble = false);
    if (await _account.signIn(again: widget.again) && mounted) {
      Navigator.pop(context, true);
    }
  }

  void _cancel() {
    unawaited(_account.cancel());
    Navigator.pop(context, false);
  }

  /// The page opened the first time one is named, where the program cannot.
  /// Not while the app is off screen, where Android drops it without a word:
  /// coming back opens it.
  void _openOnce() {
    if (_opened ||
        _account.cli.opensSignInPage ||
        _account.stage is! CliWaiting) {
      return;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) unawaited(_open());
  }

  Future<void> _open() async {
    final stage = _account.stage;
    if (stage is! CliWaiting) return;
    setState(() {
      _opened = true;
      _refused = false;
      // A page only printed may end in a code.
      if (!stage.page.asked) _trouble = true;
    });
    var opened = false;
    try {
      opened = await ref
          .read(linkOpenerProvider)
          .openSignIn(context, stage.page.url, title: _title);
    } catch (e) {
      logFailure("cli", "opening the sign-in page", e);
    }
    // The link to copy is what is left.
    if (!opened && mounted) setState(() => _refused = _trouble = true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _account,
    builder: (context, _) => AlertDialog(
      title: Text(_title),
      content: SizedBox(
        width: 420,
        child: switch (_account.stage) {
          CliInstalling(:final progress) => _Busy(
            context.tr.models.installingName(
              name: _account.cli.config.displayName,
            ),
            value: progress?.bar,
          ),
          CliWaiting(:final page)
              when _opened || _account.cli.opensSignInPage =>
            _SignInPage(
              page: page.url,
              needsCode: _account.cli.signInNeedsCode,
              refused: _refused,
              trouble: _trouble,
              code: _code,
              onOpen: () => unawaited(_open()),
              onTrouble: () => setState(() => _trouble = !_trouble),
              onCode: () => _account.answer(_code.text),
            ),
          CliStarting() ||
          CliWaiting() => _Busy(context.tr.models.startingTheSignIn),
          CliFinishing() => _Busy(context.tr.models.finishingTheSignIn),
          CliFailed(:final reason) => Text(
            reason ?? context.tr.models.theSignInDidNot,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          CliChecking() || CliSignedIn() || CliSignedOut() => _Busy(
            context.tr.models.checkingWhetherYouAreSigned,
          ),
        },
      ),
      actions: [
        TextButton(onPressed: _cancel, child: Text(context.tr.common.cancel)),
        if (_account.stage is CliFailed)
          FilledButton(
            onPressed: () => unawaited(_run()),
            child: Text(context.tr.common.tryAgain),
          ),
      ],
    ),
  );
}

class _Busy extends StatelessWidget {
  const _Busy(this.text, {this.value});

  final String text;
  final double? value;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(text),
      const SizedBox(height: 16),
      LinearProgressIndicator(value: value),
    ],
  );
}

/// What is left to do once the page is open: finish there. Copying its link
/// and pasting a code are folded under "Having trouble?", but for a program
/// that [needsCode] every time, whose field is in plain sight.
class _SignInPage extends StatelessWidget {
  const _SignInPage({
    required this.page,
    required this.needsCode,
    required this.refused,
    required this.trouble,
    required this.code,
    required this.onOpen,
    required this.onTrouble,
    required this.onCode,
  });

  final Uri page;
  final bool needsCode;

  /// Whether nothing on this device opened it.
  final bool refused;
  final bool trouble;
  final TextEditingController code;
  final VoidCallback onOpen;
  final VoidCallback onTrouble;
  final VoidCallback onCode;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr.models;
    final field = TextField(
      controller: code,
      decoration: InputDecoration(
        hintText: tr.code,
        suffixIcon: IconButton(
          tooltip: tr.sendTheCode,
          icon: const Icon(Icons.send),
          onPressed: onCode,
        ),
      ),
      onSubmitted: (_) => onCode(),
    );
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            refused
                ? tr.noBrowserOpenedCopyThe
                : needsCode
                ? tr.signInThenPasteTheCode
                : tr.finishSigningInInYour,
          ),
          if (needsCode) ...[const SizedBox(height: 16), field],
          const SizedBox(height: 16),
          OutlinedButton(onPressed: onOpen, child: Text(tr.openItAgain)),
          const SizedBox(height: 8),
          Disclosure(
            label: tr.havingTrouble,
            open: trouble,
            onToggle: onTrouble,
            builder: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  icon: const Icon(Icons.copy),
                  label: Text(tr.copyTheLink),
                  onPressed: () => copyToClipboard(
                    context,
                    "$page",
                    said: context.tr.chat.copiedLink,
                  ),
                ),
                if (!needsCode) ...[
                  const SizedBox(height: 8),
                  Text(tr.ifThePageShowsA),
                  const SizedBox(height: 8),
                  field,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The sign-in of [config]'s program where a provider on it is set up:
/// whether the account in the entry's own folder is signed in, as the
/// program says itself, and the way to sign it in — [CliSignInDialog], the
/// one the welcome tour opens — or, signed in, out and into another.
class CliAccountSection extends ConsumerStatefulWidget {
  const CliAccountSection({super.key, required this.config});

  final LlmProviderConfig config;

  @override
  ConsumerState<CliAccountSection> createState() => _CliAccountSectionState();
}

class _CliAccountSectionState extends ConsumerState<CliAccountSection> {
  late final _account = CliAccount(
    ProviderScope.containerOf(context, listen: false),
    widget.config,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_account.check());
  }

  @override
  void dispose() {
    _account.dispose();
    super.dispose();
  }

  Future<void> _signIn({bool again = false}) => showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => CliSignInDialog(account: _account, again: again),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _account,
      builder: (context, _) => switch (_account.stage) {
        CliSignedIn() => Row(
          children: [
            Icon(Icons.check_circle, color: scheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.tr.models.signedInToYourPlan(plan: _account.plan),
              ),
            ),
            TextButton(
              onPressed: () => _signIn(again: true),
              child: Text(context.tr.models.signInAgain),
            ),
          ],
        ),
        CliSignedOut() => Row(
          children: [
            Icon(Icons.account_circle_outlined, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(child: Text(context.tr.models.notSignedIn)),
            FilledButton.tonal(
              onPressed: _signIn,
              child: Text(context.tr.models.signIn),
            ),
          ],
        ),
        _ => Row(
          children: [
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Text(context.tr.models.checkingTheSignIn),
          ],
        ),
      },
    );
  }
}
