import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/import/import_tool.dart";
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
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_core/view/widgets/scrolling.dart";

import "../../app/first_run.dart";
import "../../app/import/import_controller.dart";
import "../../app/import/import_sources.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../app_licence.dart";
import "../initial_setup_gate.dart";
import "../tutorial.dart" show openTutorialIfNeeded;
import "../widgets/app_mark.dart";
import "../widgets/checkbox_card.dart";
import "../widgets/section_header.dart";
import "connect_model.dart";
import "import_page.dart";
import "slide.dart";

/// What a launch shows over the app: the setup where a step of its plan is not
/// done, then, until it is finished, the tour, or past it the model page alone
/// where a migration asked for it again, and then the tutorial while it has not
/// been finished.
Future<void> openFirstRun(BuildContext context, WidgetRef ref) async {
  final navigator = Navigator.of(context);
  if (setupNeeded(ref)) {
    await navigator.push(
      MaterialPageRoute<void>(builder: (_) => const SetupPage()),
    );
  }
  if (!context.mounted) return;
  final settings = ref.read(appSettingsProvider);
  if (!settings.licenceAccepted || !settings.providerSet) {
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => settings.licenceAccepted
            ? const ConnectModelPage()
            : const WelcomePage(),
      ),
    );
  }
  if (!context.mounted) return;
  await openTutorialIfNeeded(context);
}

/// The welcome tour. On a first launch it is the way into the app and cannot be
/// left but by Done; replayed ([welcomeRoute]) it is a page like any other.
class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key, this.replay = false});

  final bool replay;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: replay,
    child: WelcomeTour(replay: replay),
  );
}

/// The tour's slides in a [PageView], so a swipe does what the buttons do.
class WelcomeTour extends ConsumerStatefulWidget {
  const WelcomeTour({super.key, this.replay = false});

  final bool replay;

  @override
  ConsumerState<WelcomeTour> createState() => _WelcomeTourState();
}

class _WelcomeTourState extends ConsumerState<WelcomeTour> {
  /// The tour is three pages: the intro (with the import cards on a desktop),
  /// the model slide, and the responsibility page.
  static const _pageCount = 3;

  final _controller = PageController();
  int _page = 0;

  /// The last page's checkbox, which holds Done, seeded from the stored tick.
  late final _accepted = ValueNotifier(
    ref.read(appSettingsProvider).licenceAccepted,
  );

  /// Raised while Done writes the welcome chat, so a second tap is not a
  /// second chat.
  final _finishing = ValueNotifier(false);

  /// Set while the import review is being pushed, so a second tap on Next
  /// does not stack a second one.
  bool _opening = false;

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

  /// Opens the import review for the tools ticked on the first page; the tour
  /// walks on to the model page when that page closes, however it was left,
  /// so the forward button never dead-ends on the review.
  Future<void> _openImport(Set<ImportTool> tools) async {
    if (_opening) return;
    _opening = true;
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => ImportPage(tools: tools)),
      );
    } finally {
      _opening = false;
    }
    if (mounted) _go(1);
  }

  Future<void> _done() {
    final navigator = Navigator.of(context);
    final app = ProviderScope.containerOf(context, listen: false);
    final replay = widget.replay;
    final overlayContext = replay ? navigator.overlay?.context : null;
    return whileBusy(context, _finishing, () async {
      await finishWelcomeTour(app);
      if (replay) {
        // Replaying the tour replays the tutorial after it too.
        await app.read(appSettingsProvider.notifier).setTutorialFinished(false);
      }
      navigator.popUntil((route) => route.isFirst);
      if (overlayContext != null && overlayContext.mounted) {
        await openTutorialIfNeeded(overlayContext);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    // The model page holds the tour until a model answers; the swipe cannot
    // go around the button.
    final gate = _page == 1 && !ref.watch(modelReadyProvider);
    // The first page's forward button is Skip when nothing is ticked to
    // import, and Next — which opens the import review — when something is.
    final importOffered = _page == 0 && ref.watch(importOfferedProvider);
    final tools = importOffered
        ? ref.watch(importControllerProvider.select((s) => s.selection.tools))
        : const <ImportTool>{};
    final nextLabel = importOffered && tools.isEmpty
        ? tr.devices.importSkip
        : tr.common.next;
    final onNext = importOffered && tools.isNotEmpty
        ? () => _openImport({...tools})
        : () => _go(_page + 1);

    return DeskScaffold(
      appBar: widget.replay ? PageBar(title: tr.settings.welcome) : null,
      body: PageView.builder(
        controller: _controller,
        physics: gate ? const NeverScrollableScrollPhysics() : null,
        onPageChanged: (page) => setState(() => _page = page),
        itemCount: _pageCount,
        itemBuilder: (context, i) => _Fade(
          controller: _controller,
          index: i,
          current: _page,
          child: switch (i) {
            0 => _IntroPage(active: _page == 0),
            1 => const ModelSlide(),
            _ => _ResponsibilityPage(accepted: _accepted),
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([_accepted, _finishing]),
          builder: (context, _) => _TourBar(
            page: _page,
            pages: _pageCount,
            onPrevious: () => _go(_page - 1),
            onNext: onNext,
            nextLabel: nextLabel,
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

class _TourBar extends StatelessWidget {
  const _TourBar({
    required this.page,
    required this.pages,
    required this.onPrevious,
    required this.onNext,
    required this.nextLabel,
    required this.onDone,
    required this.nextEnabled,
    required this.doneEnabled,
  });

  final int page;
  final int pages;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  /// What the forward button says: Next, or Skip on the first page when
  /// nothing is ticked to import.
  final String nextLabel;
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
                  child: Text(context.tr.common.back),
                ),
              const Spacer(),
              last
                  ? FilledButton(
                      onPressed: doneEnabled ? onDone : null,
                      child: Text(context.tr.common.done),
                    )
                  : FilledButton(
                      onPressed: nextEnabled ? onNext : null,
                      child: Text(nextLabel),
                    ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A slide's frame: centred, never wider than reads well.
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

/// The mark, the name, one line and one point at a time under it, then on a
/// desktop the tools whose data Entoli can import.
class _IntroPage extends ConsumerStatefulWidget {
  const _IntroPage({required this.active});

  /// Whether the tour is showing this page: a timer runs only while it is.
  final bool active;

  @override
  ConsumerState<_IntroPage> createState() => _IntroPageState();
}

class _IntroPageState extends ConsumerState<_IntroPage> {
  /// How long one point stands before the next takes its place.
  static const _interval = Duration(seconds: 4);

  /// Each a name and, where it needs one, a line saying what it means.
  static final _features = <(IconData, Phrase, Phrase?)>[
    (
      Icons.hub_outlined,
      Phrase((tr) => tr.devices.connectAndUseAllYour),
      Phrase((tr) => tr.devices.ollamaCloudMistralOpenAIAnthropic),
    ),
    (Icons.memory, Phrase((tr) => tr.devices.dataAndProcessingOnYour), null),
    (
      Icons.bolt_outlined,
      Phrase((tr) => tr.devices.automateTheBoringPartsOf),
      Phrase((tr) => tr.devices.automateTasksAcrossYourDevice),
    ),
    (
      Icons.sync,
      Phrase((tr) => tr.devices.syncAcrossDevices),
      Phrase((tr) => tr.devices.entoliCanSyncYourChats),
    ),
    (
      Icons.lock_outline,
      Phrase((tr) => tr.devices.trulyPrivate),
      Phrase((tr) => tr.devices.youControlWhoSeesYour),
    ),
  ];

  int _index = 0;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant _IntroPage old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Steps to the next point every [_interval] while the page is on screen;
  /// none where motion is off, or while another page covers the tour.
  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!widget.active) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    _timer = Timer.periodic(_interval, (_) {
      if (!mounted || !widget.active) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      setState(() => _index = (_index + 1) % _features.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tr = context.tr;
    final (icon, title, detail) = _features[_index];
    final still = MediaQuery.disableAnimationsOf(context);
    final offered = ref.watch(importOfferedProvider);
    final sources = offered ? ref.watch(importSourcesProvider) : const [];
    final selected = offered
        ? ref.watch(importControllerProvider.select((s) => s.selection.tools))
        : const <ImportTool>{};
    return _Frame(
      children: [
        // The front page's masthead, so centred where the slides after it
        // are set flush left.
        const Center(child: AppMark(size: 76)),
        const SizedBox(height: 20),
        Text(
          tr.devices.welcomeToEntoli,
          textAlign: TextAlign.center,
          style: theme.textTheme.displaySmall,
        ),
        const SizedBox(height: 12),
        Text(
          tr.devices.anAssistantThatRunsOn,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        // One point at a time in a slot of its own height, so the page does
        // not jump as the points take turns. Where motion is off the points
        // do not step, so all of them are shown at once instead — nothing
        // would reach the later ones otherwise.
        if (still)
          Column(
            children: [
              for (final (pointIcon, pointTitle, pointDetail) in _features)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(pointIcon, color: scheme.onSurfaceVariant, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              pointTitle.said(tr),
                              style: theme.textTheme.titleSmall,
                            ),
                            if (pointDetail != null)
                              mutedParagraph(context, pointDetail.said(tr)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          )
        else
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 450),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.12),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: ConstrainedBox(
              key: ValueKey(_index),
              constraints: const BoxConstraints(minHeight: 136),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: scheme.onSurfaceVariant, size: 28),
                  const SizedBox(height: 8),
                  Text(
                    title.said(tr),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                  if (detail != null) ...[
                    const SizedBox(height: 4),
                    mutedParagraph(
                      context,
                      detail.said(tr),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (sources.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            tr.devices.entoliCanImportYourData,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final twoUp = constraints.maxWidth >= 360;
              final width = twoUp
                  ? (constraints.maxWidth - 8) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final source in sources)
                    SizedBox(
                      width: width,
                      child: CheckboxCard(
                        checked: selected.contains(source.tool),
                        onChanged: (on) => ref
                            .read(importControllerProvider.notifier)
                            .toggleTool(source.tool, on),
                        title: source.tool.label,
                        leading: ProviderLogoMark(source.tool.logo, size: 28),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

/// The last page: the agent can be wrong, what it is let do is the user's call,
/// and the licence it comes under. The checkbox is at the end of the licence,
/// so reaching it means scrolling past it; ticked, it is pinned under it.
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
      title: context.tr.devices.untickTheLicence,
      message: context.tr.devices.byUntickingTheAppWill,
      confirmLabel: context.tr.devices.restart,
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
          title: Text(context.tr.devices.iHaveReadTheLicence),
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
                    title: context.tr.devices.checkItsWork,
                    standfirst: context.tr.devices.scrollToTheBottomTo,
                  ),
                  const SizedBox(height: 16),
                  // Only the head and the box are outside the scroll, so a
                  // short window still has room for the licence.
                  // A wash rather than a card: the licence is set apart within
                  // the page, not lifted off it.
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
                                context.tr.devices.aiCanMakeMistakesReview,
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
                  context.tr.devices.scrollToTheEndTo,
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
