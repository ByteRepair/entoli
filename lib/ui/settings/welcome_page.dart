import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/foundation.dart" show LicenseParagraph;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/desk.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/paper.dart";
import "package:entoli_core/view/widgets/scrolling.dart";

import "../../app/first_run.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../app_licence.dart";
import "../initial_setup_gate.dart";
import "../widgets/app_mark.dart";
import "connect_model.dart";
import "slide.dart";

/// What a launch shows over the app: the setup where a step of its plan is
/// not done — every step on the first launch, after it only those that
/// repeat, such as a model catalog that has gone — then, until it is
/// finished, the tour, or past it the model page alone where a migration
/// asked for it again.
Future<void> openFirstRun(BuildContext context, WidgetRef ref) async {
  final navigator = Navigator.of(context);
  final settings = ref.read(appSettingsProvider);
  if (setupNeeded(ref)) {
    await navigator.push(
      MaterialPageRoute<void>(builder: (_) => const SetupPage()),
    );
  }
  if (settings.licenceAccepted && settings.providerSet) return;
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => settings.licenceAccepted
          ? const ConnectModelPage()
          : const WelcomePage(),
    ),
  );
}

/// The welcome tour: what Entoli is, a model to answer with, what else
/// there is to set up, and the licence to agree to. On a first launch it is
/// the way into the app and cannot be left but by Done; replayed
/// ([welcomeRoute]) it is a page like any other.
class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key, this.replay = false});

  final bool replay;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: replay,
    child: WelcomeTour(replay: replay),
  );
}

/// The tour's slides in a [PageView], so a swipe does what the buttons do,
/// the buttons animating between them. The slides are read, so they lie on
/// the sheet; the bar that walks them lies on the desk.
class WelcomeTour extends ConsumerStatefulWidget {
  const WelcomeTour({super.key, this.replay = false});

  final bool replay;

  @override
  ConsumerState<WelcomeTour> createState() => _WelcomeTourState();
}

class _WelcomeTourState extends ConsumerState<WelcomeTour> {
  final _controller = PageController();
  int _page = 0;

  /// The last page's checkbox, which holds Done. Seeded from the stored tick.
  late final _accepted = ValueNotifier(
    ref.read(appSettingsProvider).licenceAccepted,
  );

  late final _pages = <Widget>[
    const _IntroPage(),
    const ModelSlide(),
    _ResponsibilityPage(accepted: _accepted),
  ];

  /// Raised while Done writes the welcome chat, so a second tap is not a
  /// second chat.
  final _finishing = ValueNotifier(false);

  @override
  void dispose() {
    _controller.dispose();
    _accepted.dispose();
    _finishing.dispose();
    super.dispose();
  }

  void _go(int page) => _controller.animateToPage(
    page,
    duration: const Duration(milliseconds: 350),
    curve: Curves.easeInOutCubic,
  );

  Future<void> _done() {
    final navigator = Navigator.of(context);
    final app = ProviderScope.containerOf(context, listen: false);
    return whileBusy(context, _finishing, () async {
      await finishWelcomeTour(app);
      navigator.popUntil((route) => route.isFirst);
    });
  }

  @override
  Widget build(BuildContext context) {
    // The model page holds the tour until a model answers; the swipe cannot
    // go around the button.
    final gate = _pages[_page] is ModelSlide && !ref.watch(modelReadyProvider);
    return DeskScaffold(
      appBar: widget.replay
          ? PageBar(title: context.tr(SettingsPhrase.welcome))
          : null,
      body: PageView.builder(
        controller: _controller,
        physics: gate ? const NeverScrollableScrollPhysics() : null,
        onPageChanged: (page) => setState(() => _page = page),
        itemCount: _pages.length,
        itemBuilder: (context, i) => _Fade(
          controller: _controller,
          index: i,
          current: _page,
          child: _pages[i],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([_accepted, _finishing]),
          builder: (context, _) => _TourBar(
            page: _page,
            pages: _pages.length,
            onPrevious: () => _go(_page - 1),
            onNext: () => _go(_page + 1),
            onDone: _done,
            nextEnabled: !gate,
            doneEnabled: _accepted.value && !_finishing.value,
          ),
        ),
      ),
    );
  }
}

/// Fades a page out as it slides away, so only one slide reads at a time.
class _Fade extends StatelessWidget {
  const _Fade({
    required this.controller,
    required this.index,
    required this.current,
    required this.child,
  });

  final PageController controller;
  final int index;

  /// The page the tour is on, for when the controller has no position.
  final int current;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    child: child,
    builder: (context, child) {
      // No position before the first layout, nor while a page covers the
      // tour; a rebuild then must not dim the page.
      final position =
          controller.hasClients && controller.position.haveDimensions
          ? controller.page ?? current.toDouble()
          : current.toDouble();
      final distance = (position - index).abs().clamp(0.0, 1.0);
      return Opacity(opacity: 1 - distance * 0.8, child: child);
    },
  );
}

/// The dots, and under them Back on the left, Next or Done on the right.
class _TourBar extends StatelessWidget {
  const _TourBar({
    required this.page,
    required this.pages,
    required this.onPrevious,
    required this.onNext,
    required this.onDone,
    required this.nextEnabled,
    required this.doneEnabled,
  });

  final int page;
  final int pages;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final Future<void> Function() onDone;
  final bool nextEnabled;
  final bool doneEnabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final last = page == pages - 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < pages; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  width: i == page ? 20 : 6,
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    // Ink, not the accent: the dots say where, they do not act.
                    color: i == page ? scheme.onSurface : scheme.outlineVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (page > 0)
                TextButton(
                  onPressed: onPrevious,
                  child: Text(context.tr(CommonPhrase.back)),
                ),
              const Spacer(),
              last
                  ? FilledButton(
                      onPressed: doneEnabled ? onDone : null,
                      child: Text(context.tr(CommonPhrase.done)),
                    )
                  : FilledButton(
                      onPressed: nextEnabled ? onNext : null,
                      child: Text(context.tr(CommonPhrase.next)),
                    ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A slide's frame: centred, never wider than reads well, scrolling only
/// where a short window cannot hold it.
class _Frame extends StatelessWidget {
  const _Frame({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight - 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    ),
  );
}

/// The mark, the name, one line, and what the app is as a short list rather
/// than a slide each.
class _IntroPage extends StatelessWidget {
  const _IntroPage();

  /// Each a name and, where it needs one, a line saying what it means.
  static const _features = <(IconData, Phrase, Phrase?)>[
    (
      Icons.hub_outlined,
      DevicesPhrase.connectAndUseAllYour,
      DevicesPhrase.ollamaCloudMistralOpenAIAnthropic,
    ),
    (Icons.memory, DevicesPhrase.dataAndProcessingOnYour, null),
    (
      Icons.bolt_outlined,
      DevicesPhrase.automateTheBoringPartsOf,
      DevicesPhrase.automateTasksAcrossYourDevice,
    ),
    (
      Icons.sync,
      DevicesPhrase.syncAcrossDevices,
      DevicesPhrase.entoliCanSyncYourChats,
    ),
    (
      Icons.lock_outline,
      DevicesPhrase.trulyPrivate,
      DevicesPhrase.youControlWhoSeesYour,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Frame(
      children: [
        // The front page's masthead, so centred where the slides after it
        // are set flush left.
        const Center(child: AppMark(size: 76)),
        const SizedBox(height: 20),
        Text(
          context.tr(DevicesPhrase.welcomeToEntoli),
          textAlign: TextAlign.center,
          style: theme.textTheme.displaySmall,
        ),
        const SizedBox(height: 12),
        Text(
          context.tr(DevicesPhrase.anAssistantThatRunsOn),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        const Divider(height: 1),
        const SizedBox(height: 8),
        ...ruled([
          for (final (icon, title, detail) in _features)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon, color: scheme.onSurfaceVariant),
              title: Text(context.tr(title)),
              subtitle: detail == null ? null : Text(context.tr(detail)),
            ),
        ]),
      ],
    );
  }
}

/// The last page: the agent can be wrong, what it is let do is the user's
/// call, and the licence it comes under. The checkbox is at the end of the
/// licence, so reaching it means scrolling past it; ticked, it is pinned
/// under the licence. Done waits on it.
class _ResponsibilityPage extends ConsumerStatefulWidget {
  const _ResponsibilityPage({required this.accepted});

  final ValueNotifier<bool> accepted;

  @override
  ConsumerState<_ResponsibilityPage> createState() =>
      _ResponsibilityPageState();
}

class _ResponsibilityPageState extends ConsumerState<_ResponsibilityPage> {
  static final _licence = appLicence.paragraphs.toList();

  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Unticking a stored tick takes the tour back with it and builds the app
  /// again, which stops what it was running and opens it on the tour.
  Future<void> _set(bool accepted) async {
    if (accepted || !ref.read(appSettingsProvider).licenceAccepted) {
      widget.accepted.value = accepted;
      return;
    }
    final restart = ref.read(appRestartProvider);
    final ok = await confirm(
      context,
      title: context.tr(DevicesPhrase.untickTheLicence),
      message: context.tr(DevicesPhrase.byUntickingTheAppWill),
      confirmLabel: context.tr(DevicesPhrase.restart),
      destructive: true,
    );
    if (!ok) return;
    await ref.read(appSettingsProvider.notifier).setLicenceAccepted(false);
    await restart.restart();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return ValueListenableBuilder(
      valueListenable: widget.accepted,
      builder: (context, accepted, _) {
        final checkbox = CheckboxListTile(
          title: Text(context.tr(DevicesPhrase.iHaveReadTheLicence)),
          value: accepted,
          onChanged: (v) => _set(v ?? false),
        );
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SlideHead(
                    title: context.tr(DevicesPhrase.checkItsWork),
                    standfirst: context.tr(DevicesPhrase.scrollToTheBottomTo),
                  ),
                  const SizedBox(height: 16),
                  // Only the head and the box are outside the scroll, so a
                  // short window still has room for the licence.
                  // A wash rather than a card: the licence is set apart
                  // within the page, not lifted off it.
                  Expanded(
                    child: Paper(
                      radius: Corners.card,
                      lifted: false,
                      colour: theme.colorScheme.surfaceContainerLow,
                      child: Scrollbar(
                        controller: _scroll,
                        // Not a ListView: a lazy list guesses its length from
                        // what it has built, and the thumb jumps as the guess
                        // changes.
                        child: SingleChildScrollView(
                          key: const ValueKey("licence"),
                          controller: _scroll,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                context.tr(
                                  DevicesPhrase.aiCanMakeMistakesReview,
                                ),
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: muted,
                                ),
                              ),
                              const SizedBox(height: 16),
                              for (final p in _licence)
                                Padding(
                                  padding: EdgeInsets.only(
                                    left: p.indent > 0 ? 16.0 * p.indent : 0,
                                    bottom: 8,
                                  ),
                                  child: Text(
                                    p.text,
                                    textAlign:
                                        p.indent ==
                                            LicenseParagraph.centeredIndent
                                        ? TextAlign.center
                                        : TextAlign.start,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              if (!accepted) checkbox,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (accepted)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: checkbox,
                    )
                  else
                    _ScrollHint(scroll: _scroll),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Says the checkbox is further down, until the licence is scrolled to it.
class _ScrollHint extends StatelessWidget {
  const _ScrollHint({required this.scroll});

  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListenableBuilder(
      listenable: scroll,
      builder: (context, _) {
        final atEnd =
            scroll.hasClients &&
            scroll.position.hasContentDimensions &&
            scroll.position.nearBottom(24);
        return AnimatedOpacity(
          opacity: atEnd ? 0 : 1,
          duration: const Duration(milliseconds: 200),
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.keyboard_double_arrow_down, size: 18, color: muted),
                const SizedBox(width: 6),
                Text(
                  context.tr(DevicesPhrase.scrollToTheEndTo),
                  style: TextStyle(color: muted),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
