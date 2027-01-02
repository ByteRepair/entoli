import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show copyToClipboard;

import "../../app/settings/provider_account.dart";
import "../../core/l10n/translation.dart";
import "../../data/builtin/llm/providers/account.dart" show SignInPage;
import "../../providers.dart";
import "../widgets/disclosure.dart";

/// [SignInDialog] over an account of [config]'s own, which goes with the
/// dialog. True once the provider says it is signed in.
Future<bool> showSignIn(
  BuildContext context,
  LlmProviderConfig config, {
  bool again = false,
}) async {
  final account = ProviderAccount(
    ProviderScope.containerOf(context, listen: false),
    config,
  );
  try {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => SignInDialog(account: account, again: again),
        ) ??
        false;
  } finally {
    account.dispose();
  }
}

/// Installs a CLI's program where Entoli has no copy of it, asks
/// [account] whether it is signed in, and where it is not, runs its
/// sign-in — out of its account first where [again].
class SignInDialog extends ConsumerStatefulWidget {
  const SignInDialog({super.key, required this.account, this.again = false});

  final ProviderAccount account;
  final bool again;

  @override
  ConsumerState<SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends ConsumerState<SignInDialog> {
  final _code = TextEditingController();

  /// Whether the app has opened the page, and whether nothing took it.
  var _opened = false;
  var _refused = false;
  var _trouble = false;
  late final AppLifecycleListener _lifecycle;

  ProviderAccount get _account => widget.account;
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

  /// The page opened the first time one is named, where the sign-in cannot.
  /// Not while the app is off screen, where Android drops it without a word:
  /// coming back opens it.
  void _openOnce() {
    if (_opened ||
        _account.provider.opensSignInPage ||
        _account.stage is! AccountWaiting) {
      return;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) unawaited(_open());
  }

  Future<void> _open() async {
    final stage = _account.stage;
    if (stage is! AccountWaiting) return;
    setState(() {
      _opened = true;
      _refused = false;
      // A page only printed may end in a code.
      if (!stage.page.asked && stage.page.code == null) _trouble = true;
    });
    var opened = false;
    try {
      opened = await ref
          .read(linkOpenerProvider)
          .openSignIn(context, stage.page.url, title: _title);
    } catch (e) {
      logFailure("account", "opening the sign-in page", e);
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
          AccountInstalling(:final progress) => _Busy(
            context.tr.models.installingName(
              name: _account.provider.config.displayName,
            ),
            value: progress?.bar,
          ),
          AccountWaiting(:final page)
              when _opened || _account.provider.opensSignInPage =>
            _SignInPage(
              page: page,
              needsCode: _account.provider.signInNeedsCode,
              refused: _refused,
              trouble: _trouble,
              code: _code,
              onOpen: () => unawaited(_open()),
              onTrouble: () => setState(() => _trouble = !_trouble),
              onCode: () => _account.answer(_code.text),
            ),
          AccountStarting() ||
          AccountWaiting() => _Busy(context.tr.models.startingTheSignIn),
          AccountFinishing() => _Busy(context.tr.models.finishingTheSignIn),
          AccountFailed(:final reason) => Text(
            reason?.said(context.tr) ?? context.tr.models.theSignInDidNot,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          AccountChecking() || AccountSignedIn() || AccountSignedOut() => _Busy(
            context.tr.models.checkingWhetherYouAreSigned,
          ),
        },
      ),
      actions: [
        TextButton(onPressed: _cancel, child: Text(context.tr.common.cancel)),
        if (_account.stage is AccountFailed)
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

/// Copying its link and pasting a code are folded under "Having trouble?",
/// but for a sign-in that [needsCode] every time, whose field is in plain
/// sight. A device sign-in's code, there to check against the page, is in
/// plain sight too.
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

  final SignInPage page;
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
    final shown = page.code;
    // A device sign-in takes nothing back: its code goes the other way.
    final pastes = shown == null;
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
          if (shown != null) ...[
            const SizedBox(height: 16),
            Text(tr.checkThePageShowsThis),
            const SizedBox(height: 8),
            SelectableText(
              shown,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ],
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
                    "${page.url}",
                    said: context.tr.chat.copiedLink,
                  ),
                ),
                if (!needsCode && pastes) ...[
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

/// The sign-in of [config]'s account where a provider on it is set up:
/// whether it is signed in, as the provider says itself, and the way to sign
/// it in — [SignInDialog], the one the welcome tour opens — or, signed in,
/// out and into another.
class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({super.key, required this.config});

  final LlmProviderConfig config;

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  late final _account = ProviderAccount(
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
    builder: (_) => SignInDialog(account: _account, again: again),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _account,
      builder: (context, _) => switch (_account.stage) {
        AccountSignedIn() => Row(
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
        AccountSignedOut() => Row(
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
