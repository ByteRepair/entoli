import "dart:async";

import "package:flutter/foundation.dart" show listEquals;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_svg/flutter_svg.dart";

import "../../../model/cards/card_script.dart";
import "../../../model/cards/layout.dart";
import "../../../model/log.dart";
import "../../../model/models.dart" show ToolCard;
import "../../../transcript/activity.dart" show CardWrite;
import "../../../transcript/handoff.dart" show linkOpenerProvider;
import "../../widgets/action_icon.dart";
import "../../widgets/notice.dart" show notify;
import "card_frame.dart";

/// A skill's card: its layout, carried on the card, filled in with its data
/// and drawn with the app's own widgets. A layout that no longer parses
/// draws nothing, and the call's label stands alone. A card with a script
/// draws the [state] it was moved to and moves by [write].
Widget? drawLayout(
  ToolCard card, {
  Map<String, dynamic>? state,
  CardWrite? write,
}) {
  final layout = _parsed[card] ??= _parse(card);
  if (layout is! _Parsed) return null;
  return LayoutCardView(
    layout.layout,
    card.data,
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
    this.script,
    this.state,
    this.write,
  });

  final CardLayout layout;

  /// What it was shown with.
  final Map<String, dynamic> data;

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
      notify(context, "This button isn't hooked up to anything");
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
    final scope = Scope(_current);
    final body = _Stack(_built(widget.layout.root.children, scope, _press));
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
              tooltip: "Reset",
              onPressed: _state == null ? null : () => unawaited(_write(null)),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a press on a button calls.
typedef _Press =
    void Function(BuildContext context, LayoutButton button, Scope scope);

/// [elements] drawn in [scope], those whose `if` does not hold left out, and
/// a list's children drawn once per item.
List<Widget> _built(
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
      LayoutRow(:final children) => Row(
        spacing: 8,
        children: [
          for (final child in _built(children, scope, press))
            child is _LayoutElementView && child.element is LayoutText
                ? Flexible(child: child)
                : child,
        ],
      ),
      LayoutColumn(:final children) => _Stack(_built(children, scope, press)),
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
        final icon? => Icon(iconOf(icon), size: 20),
        null => const SizedBox.shrink(),
      },
      LayoutRule() => const CardRule(),
      final LayoutSvg drawing => _SvgView(drawing, scope),
      LayoutProgress(:final value) => LinearProgressIndicator(
        value: (double.tryParse(value.fill(scope)) ?? 0).clamp(0, 1),
      ),
      LayoutLink(:final href, :final text) => _link(context, ref, href, text),
      final LayoutButton button => Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => press(context, button, scope),
          child: Text(button.text.fill(scope)),
        ),
      ),
      LayoutFold(:final after, :final children) => _Fold(
        _built(children, scope, press),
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

/// A drawing with its fields filled in, kept until the values they read
/// change, so a rebuild does not build and parse the markup again.
class _SvgView extends StatefulWidget {
  const _SvgView(this.drawing, this.scope);

  final LayoutSvg drawing;
  final Scope scope;

  @override
  State<_SvgView> createState() => _SvgViewState();
}

class _SvgViewState extends State<_SvgView> {
  List<Object?>? _read;
  late String _svg;

  @override
  Widget build(BuildContext context) {
    final read = [
      for (final binding in widget.drawing.bindings)
        binding.valueIn(widget.scope),
    ];
    if (_read == null || !listEquals(read, _read)) {
      _read = read;
      _svg = widget.drawing.fill(widget.scope);
    }
    // currentColor is the text's colour, so a one-colour drawing follows
    // the theme the way the app's own icons do.
    return SvgPicture.string(
      _svg,
      theme: SvgTheme(currentColor: Theme.of(context).colorScheme.onSurface),
      alignment: Alignment.centerLeft,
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
        child: Text("Show $hidden more"),
      ),
    ]);
  }
}

IconData iconOf(CardIcon icon) => switch (icon) {
  CardIcon.sun => Icons.wb_sunny_outlined,
  CardIcon.cloud => Icons.cloud_outlined,
  CardIcon.rain => Icons.water_drop_outlined,
  CardIcon.snow => Icons.ac_unit,
  CardIcon.storm => Icons.thunderstorm_outlined,
  CardIcon.fog => Icons.foggy,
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
