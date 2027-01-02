import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_svg/flutter_svg.dart";

import "../../../model/cards/card_script.dart";
import "../../../model/cards/forecast.dart" show Sky;
import "../../../model/cards/layout.dart";
import "../../../model/log.dart";
import "../../../model/models.dart" show ToolCard;
import "../../../transcript/activity.dart" show CardWrite;
import "../../../transcript/handoff.dart" show linkOpenerProvider;
import "../../translation.dart";
import "../../widgets/action_icon.dart";
import "../../widgets/notice.dart" show notify;
import "card_frame.dart";
import "card_images.dart";
import "sky_icons.dart";

/// A skill's card: its layout, carried on the card, filled in with its data
/// and drawn with the app's own widgets. A layout that no longer parses
/// draws nothing, and the call's label stands alone. A card with a script
/// draws the [state] it was moved to and moves by [write], its `<img>`s read
/// from [images].
Widget? drawLayout(
  ToolCard card, {
  CardImages images = CardImages.none,
  Map<String, dynamic>? state,
  CardWrite? write,
}) {
  final layout = _parsed[card] ??= _parse(card);
  if (layout is! _Parsed) return null;
  return LayoutCardView(
    layout.layout,
    card.data,
    images: images,
    script: layout.script,
    state: state,
    write: write,
  );
}

typedef _Parsed = ({CardLayout layout, CardScript? script});

/// A card's layout and script once parsed, or false where either would not,
/// so a rebuild does not parse them again.
final _parsed = Expando<Object>("card layout");

Object _parse(ToolCard card) {
  try {
    return (
      layout: CardLayout.parse(card.layout!),
      script: switch (card.script) {
        final source? => CardScript.parse(source),
        null => null,
      },
    );
  } on LayoutError {
    return false;
  } on CardScriptError {
    return false;
  }
}

/// Where nothing can write the card's state (a shared chat page, a
/// sub-agent's transcript) it still moves, in memory: shown again, it is
/// back to what was saved.
class LayoutCardView extends StatefulWidget {
  const LayoutCardView(
    this.layout,
    this.data, {
    super.key,
    this.images = CardImages.none,
    this.script,
    this.state,
    this.write,
  });

  final CardLayout layout;

  /// What it was shown with.
  final Map<String, dynamic> data;

  final CardImages images;

  final CardScript? script;
  final Map<String, dynamic>? state;
  final CardWrite? write;

  @override
  State<LayoutCardView> createState() => _LayoutCardViewState();
}

class _LayoutCardViewState extends State<LayoutCardView> {
  /// The last press's state, ahead of [LayoutCardView.state]: where a write
  /// takes a round trip (a mirror), a second press builds on the first. A
  /// record so a reset (null) is told apart from no move yet.
  ({Map<String, dynamic>? state})? _moved;

  Map<String, dynamic>? get _state =>
      _moved == null ? widget.state : _moved!.state;

  Map<String, dynamic> get _current => _state ?? widget.data;

  @override
  void didUpdateWidget(LayoutCardView old) {
    super.didUpdateWidget(old);
    // A state that arrived, or another card in this place, supersedes it.
    if (widget.state != old.state ||
        widget.data != old.data ||
        widget.layout != old.layout ||
        widget.script != old.script) {
      _moved = null;
    }
  }

  Future<void> _write(Map<String, dynamic>? state) async {
    setState(() => _moved = (state: state));
    await widget.write?.call(state);
  }

  /// The script's answer to [button], written as the card's state. A script
  /// that fails leaves the card where it was. A card with no script yet, as
  /// while one is being made, says so rather than doing nothing silently.
  void _press(BuildContext context, LayoutButton button, Scope scope) {
    final script = widget.script;
    if (script == null) {
      notify(context, context.tr.view.thisButtonIsntHookedUp);
      return;
    }
    try {
      unawaited(
        _write(
          script.update(
            _current,
            on: button.on,
            value: button.value?.fill(scope),
          ),
        ),
      );
    } on CardScriptError catch (e) {
      logFailure("cards", "update on ${button.on} failed: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = Scope(_current, tr: context.tr);
    final body = CardImagesScope(
      images: widget.images,
      child: _Stack(_built(widget.layout.root.children, scope, _press)),
    );
    if (widget.script == null) return CardFrame(child: body);
    return CardFrame(
      child: Stack(
        children: [
          Padding(padding: const EdgeInsets.only(right: 28), child: body),
          Positioned(
            top: -6,
            right: -6,
            child: ActionIcon(
              icon: Icons.restart_alt,
              tooltip: context.tr.common.reset,
              onPressed: _state == null ? null : () => unawaited(_write(null)),
            ),
          ),
        ],
      ),
    );
  }
}

typedef _Press =
    void Function(BuildContext context, LayoutButton button, Scope scope);

/// [elements] drawn in [scope], those whose `if` does not hold left out, and
/// a list's children drawn once per item.
List<_LayoutElementView> _built(
  List<LayoutElement> elements,
  Scope scope,
  _Press press,
) => [
  for (final element in elements)
    if (element.when == null || scope.holds(element.when!))
      if (element is LayoutList)
        for (final item in _items(element, scope))
          ..._built(element.children, scope.withItem(element.as, item), press)
      else
        _LayoutElementView(element, scope, press),
];

List<Object?> _items(LayoutList list, Scope scope) =>
    switch (list.each.valueIn(scope)) {
      final List<Object?> items => items,
      _ => const [],
    };

class _LayoutElementView extends ConsumerWidget {
  const _LayoutElementView(this.element, this.scope, this.press);

  final LayoutElement element;
  final Scope scope;
  final _Press press;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return switch (element) {
      LayoutRow(:final children) => _row(_built(children, scope, press)),
      LayoutColumn(:final children) => _Stack(_built(children, scope, press)),
      LayoutText(:final text, :final role, :final lines) => Text(
        text.fill(scope),
        maxLines: lines,
        overflow: lines == null ? null : TextOverflow.ellipsis,
        style: switch (role) {
          TextRole.title => theme.textTheme.titleMedium,
          TextRole.body => theme.textTheme.bodyMedium,
          TextRole.label => theme.textTheme.labelLarge,
          TextRole.caption => theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        },
      ),
      LayoutIcon(:final name) => switch (CardIcon.values.asNameMap()[name.fill(
        scope,
      )]) {
        final icon? => Icon(icon.picture, size: 20),
        null => const SizedBox.shrink(),
      },
      LayoutRule() => const CardRule(),
      final LayoutSvg drawing => _SvgView(drawing, scope),
      final LayoutImage image => _ImageView(image, scope),
      LayoutProgress(:final value) => LinearProgressIndicator(
        value: (double.tryParse(value.fill(scope)) ?? 0).clamp(0, 1),
      ),
      LayoutLink(:final href, :final text) => _link(context, ref, href, text),
      LayoutButton(:final selected?) && final button => ChoiceChip(
        label: Text(button.text.fill(scope)),
        selected: scope.holds(selected),
        onSelected: (_) => press(context, button, scope),
      ),
      final LayoutButton button => Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: TextButton(
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          onPressed: () => press(context, button, scope),
          child: Text(button.text.fill(scope)),
        ),
      ),
      LayoutSpacer() => const SizedBox.shrink(),
      LayoutFold(:final after, :final children) => _Fold(
        _built(children, scope, press),
        after: after,
      ),
      // Drawn by their parents: the root is the frame, a list its items.
      LayoutCard() || LayoutList() => const SizedBox.shrink(),
    };
  }

  /// A row's children side by side; at a spacer, what is after it goes to
  /// the end, given up to half the row, and what is before has the rest.
  static Widget _row(List<_LayoutElementView> views) {
    Widget line(Iterable<_LayoutElementView> views, {bool shrink = false}) =>
        Row(
          spacing: 8,
          mainAxisSize: shrink ? MainAxisSize.min : MainAxisSize.max,
          children: [
            for (final view in views)
              view.element.ownWidth ? view : Flexible(child: view),
          ],
        );
    final at = views.indexWhere((view) => view.element is LayoutSpacer);
    if (at < 0) return line(views);
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        spacing: 8,
        children: [
          Expanded(child: line(views.take(at))),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth / 2),
            child: line(views.skip(at + 1), shrink: true),
          ),
        ],
      ),
    );
  }

  Widget _link(
    BuildContext context,
    WidgetRef ref,
    Template href,
    Template text,
  ) {
    final url = href.fill(scope);
    final words = text.fill(scope);
    final link = Uri.tryParse(url);
    final opens =
        link != null && (link.isScheme("https") || link.isScheme("http"));
    final theme = Theme.of(context);
    return InkWell(
      onTap: opens
          ? () => ref.read(linkOpenerProvider).open(context, link)
          : null,
      child: Text(
        words.isEmpty ? url : words,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: opens ? theme.colorScheme.primary : null,
        ),
      ),
    );
  }
}

/// A drawing with its fields filled in. flutter_svg caches what it parsed
/// by the markup, so a rebuild with the same values parses nothing again.
class _SvgView extends StatelessWidget {
  const _SvgView(this.drawing, this.scope);

  final LayoutSvg drawing;
  final Scope scope;

  // currentColor is the text's colour, so a one-colour drawing follows the
  // theme the way the app's own icons do.
  @override
  Widget build(BuildContext context) => SvgPicture.string(
    drawing.fill(scope),
    theme: SvgTheme(currentColor: Theme.of(context).colorScheme.onSurface),
    alignment: Alignment.centerLeft,
  );
}

/// An image at the card's width, decoded at that width so its memory is the
/// card's size and not the file's. Until it is read, where it is missing and
/// where it will not decode, nothing stands in its place.
class _ImageView extends ConsumerWidget {
  const _ImageView(this.image, this.scope);

  final LayoutImage image;
  final Scope scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final src = image.src.fill(scope).trim();
    final bytes = CardImages.of(context).watch(ref, src).value;
    if (bytes == null) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.maxWidth * MediaQuery.devicePixelRatioOf(context);
        return Align(
          alignment: Alignment.centerLeft,
          child: Image.memory(
            bytes,
            // Image asserts a cacheWidth above 0, which a squeezed row gives.
            cacheWidth: width.isFinite && width >= 1 ? width.round() : null,
            // A new width re-decodes; keep the old frame until it is done.
            gaplessPlayback: true,
            semanticLabel: image.alt?.fill(scope),
            errorBuilder: (_, error, _) {
              logFailure("cards", "<img src=\"$src\"> did not decode", error);
              return const SizedBox.shrink();
            },
          ),
        );
      },
    );
  }
}

/// Children one under another, as a card's body and a `<column>` are.
class _Stack extends StatelessWidget {
  const _Stack(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: children,
  );
}

class _Fold extends StatefulWidget {
  const _Fold(this.children, {required this.after});

  final List<Widget> children;
  final int after;

  @override
  State<_Fold> createState() => _FoldState();
}

class _FoldState extends State<_Fold> {
  var _open = false;

  @override
  Widget build(BuildContext context) {
    final hidden = widget.children.length - widget.after;
    if (_open || hidden <= 0) return _Stack(widget.children);
    return _Stack([
      ...widget.children.take(widget.after),
      TextButton(
        onPressed: () => setState(() => _open = true),
        child: Text(context.tr.view.showHiddenMore(hidden: hidden)),
      ),
    ]);
  }
}

extension on CardIcon {
  IconData get picture => switch (this) {
    CardIcon.sun => iconOfSky(Sky.clear),
    CardIcon.cloud => iconOfSky(Sky.cloudy),
    CardIcon.rain => iconOfSky(Sky.rain),
    CardIcon.snow => iconOfSky(Sky.snow),
    CardIcon.storm => iconOfSky(Sky.thunder),
    CardIcon.fog => iconOfSky(Sky.fog),
    CardIcon.wind => Icons.air,
    CardIcon.calendar => Icons.calendar_today_outlined,
    CardIcon.clock => Icons.schedule,
    CardIcon.location => Icons.place_outlined,
    CardIcon.person => Icons.person_outline,
    CardIcon.mail => Icons.mail_outline,
    CardIcon.link => Icons.link,
    CardIcon.search => Icons.search,
    CardIcon.star => Icons.star_outline,
    CardIcon.check => Icons.check,
    CardIcon.warning => Icons.warning_amber_outlined,
    CardIcon.info => Icons.info_outline,
  };
}
