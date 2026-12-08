import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_svg/flutter_svg.dart";

import "../../../model/cards/forecast.dart" show Sky;
import "../../../model/cards/layout.dart";
import "../../../model/models.dart" show ToolCard;
import "../../../transcript/handoff.dart" show linkOpenerProvider;
import "card_frame.dart";
import "forecast_card.dart" show iconOfSky;

/// A skill's card: its layout, carried on the card, filled in with its data
/// and drawn with the app's own widgets. A layout that no longer parses
/// draws nothing, and the call's label stands alone.
Widget? drawLayout(ToolCard card) {
  final layout = _layouts[card] ??= _parse(card.layout!);
  if (layout is! CardLayout) return null;
  return _LayoutCardView(layout, Scope(card.data));
}

/// A card's layout once parsed, or false where it would not, so a rebuild
/// does not parse it again.
final _layouts = Expando<Object>("card layout");

Object _parse(String xml) {
  try {
    return CardLayout.parse(xml);
  } on LayoutError {
    return false;
  }
}

class _LayoutCardView extends StatelessWidget {
  const _LayoutCardView(this.layout, this.scope);

  final CardLayout layout;
  final Scope scope;

  @override
  Widget build(BuildContext context) =>
      CardFrame(child: _Stack(_built(layout.root.children, scope)));
}

/// [elements] drawn in [scope], those whose `if` does not hold left out, and
/// a list's children drawn once per item.
List<_LayoutElementView> _built(List<LayoutElement> elements, Scope scope) => [
  for (final element in elements)
    if (element.when == null || scope.holds(element.when!))
      if (element is LayoutList)
        for (final item in _items(element, scope))
          ..._built(element.children, scope.withItem(element.as, item))
      else
        _LayoutElementView(element, scope),
];

List<Object?> _items(LayoutList list, Scope scope) =>
    switch (list.each.valueIn(scope)) {
      final List<Object?> items => items,
      _ => const [],
    };

class _LayoutElementView extends ConsumerWidget {
  const _LayoutElementView(this.element, this.scope);

  final LayoutElement element;
  final Scope scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return switch (element) {
      LayoutRow(:final children) => Row(
        spacing: 8,
        children: [
          for (final child in _built(children, scope))
            child.element.ownWidth ? child : Flexible(child: child),
        ],
      ),
      LayoutColumn(:final children) => _Stack(_built(children, scope)),
      LayoutText(:final text, :final role) => Text(
        text.fill(scope),
        style: switch (role) {
          TextRole.title => theme.textTheme.titleMedium,
          TextRole.body => theme.textTheme.bodyMedium,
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
      LayoutProgress(:final value) => LinearProgressIndicator(
        value: (double.tryParse(value.fill(scope)) ?? 0).clamp(0, 1),
      ),
      LayoutLink(:final href, :final text) => _link(context, ref, href, text),
      LayoutFold(:final after, :final children) => _Fold(
        _built(children, scope),
        after: after,
      ),
      // Drawn by their parents: the root is the frame, a list its items.
      LayoutCard() || LayoutList() => const SizedBox.shrink(),
    };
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
        child: Text("Show $hidden more"),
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
