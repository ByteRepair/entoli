// The store listing's images: each store screenshot in a device frame beside
// its caption, at the same pixel size. Not a `_test.dart` file, so
// `flutter test` skips it; `tool/store_listing.sh` runs it over what
// `tool/screenshots.sh` wrote.
import "dart:io";
import "dart:ui" as ui;

import "package:entoli_core/view/fonts.dart";
import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "devices.dart";

/// The screenshots read, and where the framed images go. Set by the wrapper.
const _shots = String.fromEnvironment("SCREENSHOTS_IN");
const _out = String.fromEnvironment("LISTING_OUT");

/// Each screenshot's caption: a headline, and a smaller line under it.
const captions = <String, (String, String?)>{
  "01-agent-at-work": (
    "Multi-agentic workflows",
    "Agentic teams, sub-agents, sub-sessions",
  ),
  "02-artifact": ("Generate interactive artifacts", null),
  "03-plan": ("Plan and execute using planning mode", null),
  "04-approval": (
    "Safe and secured with a layered sandbox and classifier approval system",
    null,
  ),
  "05-voice": ("Chat with your agent with voice mode", null),
  "06-marketplace": (
    "Find ready-made skills and agents in the marketplace",
    null,
  ),
};

// Morning Edition's primary and the colours that sit on it.
const _background = Color(0xFF7A1F2B);
const _headline = Color(0xFFFFF8F0);
const _subtitle = Color(0xFFF4E1DD);
const _bezel = Color(0xFF1C1A17);
const _bezelEdge = Color(0xFF3A3631);
const _laptopBase = Color(0xFFC9C2B6);
const _laptopNotch = Color(0xFFA8A093);

final _boundary = GlobalKey();

/// A hyphenated word kept on one line: a line may break after a hyphen.
String _unbroken(String text) => text.replaceAll("-", "\u2060-\u2060");

/// Landscape puts the caption on the left; portrait above, since beside it a
/// portrait frame would be half the canvas wide.
class ListingImage extends StatelessWidget {
  const ListingImage({
    super.key,
    required this.shot,
    required this.size,
    required this.headline,
    this.subtitle,
    this.laptop = false,
  });

  final ui.Image shot;
  final Size size;
  final String headline;
  final String? subtitle;
  final bool laptop;

  @override
  Widget build(BuildContext context) {
    final side = size.width > size.height;
    final margin = size.shortestSide * 0.06;
    final unit = side ? size.shortestSide * 0.065 : size.width * 0.075;
    final align = side ? TextAlign.left : TextAlign.center;
    final caption = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: side
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          _unbroken(headline),
          textAlign: align,
          style: TextStyle(
            fontFamily: displayFamily,
            fontWeight: FontWeight.w700,
            fontSize: unit,
            height: 1.2,
            color: _headline,
          ),
        ),
        if (subtitle case final subtitle?) ...[
          SizedBox(height: unit * 0.4),
          Text(
            _unbroken(subtitle),
            textAlign: align,
            style: TextStyle(
              fontFamily: bodyFamily,
              fontSize: unit * 0.5,
              height: 1.4,
              color: _subtitle,
            ),
          ),
        ],
      ],
    );
    final frame = _Frame(shot: shot, laptop: laptop);
    return ColoredBox(
      color: _background,
      child: Padding(
        padding: EdgeInsets.all(margin),
        child: side
            ? Row(
                children: [
                  SizedBox(width: size.width * 0.34, child: caption),
                  SizedBox(width: margin),
                  Expanded(child: Center(child: frame)),
                ],
              )
            : Column(
                children: [
                  SizedBox(height: margin * 0.4),
                  caption,
                  Expanded(child: Center(child: frame)),
                ],
              ),
      ),
    );
  }
}

/// The screenshot in a bezel, as large as the space allows; a laptop adds a
/// base wider than the screen.
class _Frame extends StatelessWidget {
  const _Frame({required this.shot, required this.laptop});

  final ui.Image shot;
  final bool laptop;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final bezelPart = laptop ? 0.025 : 0.035;
      final basePart = laptop ? 0.06 : 0.0;
      final baseWiden = laptop ? 1.12 : 1.0;
      final aspect = shot.height / shot.width;
      // Everything in screen widths; the shadow's room on every side.
      final shadowPart = 2 * bezelPart;
      final width = (1 + 2 * bezelPart) * baseWiden + 2 * shadowPart;
      final height = aspect + 2 * bezelPart + basePart + 2 * shadowPart;
      final screen = [
        box.maxWidth / width,
        box.maxHeight / height,
      ].reduce((a, b) => a < b ? a : b);
      final bezel = screen * bezelPart;
      final radius = bezel * (laptop ? 1.2 : 2.6);
      final display = Container(
        padding: EdgeInsets.all(bezel),
        decoration: BoxDecoration(
          color: _bezel,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: _bezelEdge, width: bezel / 8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: bezel * 2,
              offset: Offset(0, bezel / 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(
            laptop ? bezel / 3 : radius - bezel,
          ),
          child: SizedBox(
            width: screen,
            height: screen * aspect,
            child: RawImage(image: shot, fit: BoxFit.fill),
          ),
        ),
      );
      if (!laptop) return display;
      final base = screen * basePart;
      final baseWidth = (screen + 2 * bezel) * baseWiden;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          display,
          Container(
            width: baseWidth,
            height: base,
            alignment: Alignment.topCenter,
            decoration: BoxDecoration(
              color: _laptopBase,
              borderRadius: BorderRadius.circular(base / 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: bezel * 2,
                  offset: Offset(0, bezel / 2),
                ),
              ],
            ),
            child: Container(
              width: baseWidth / 6,
              height: base / 3,
              decoration: BoxDecoration(
                color: _laptopNotch,
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(base / 6),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

void main() {
  if (_shots.isEmpty || _out.isEmpty) {
    throw StateError("run through tool/store_listing.sh");
  }

  setUpAll(loadFonts);

  for (final device in devices) {
    // The desktop's screenshots are for the docs, no store's listing.
    if (device.store == "desktop") continue;
    for (final MapEntry(key: file, value: (headline, subtitle))
        in captions.entries) {
      testWidgets("${device.store}/${device.name}/$file", (tester) async {
        tester.view
          ..physicalSize = device.pixels
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final source = File(
          p.join(_shots, device.store, device.name, "$file.png"),
        );
        final shot = (await tester.runAsync(() async {
          final codec = await ui.instantiateImageCodec(
            await source.readAsBytes(),
          );
          return (await codec.getNextFrame()).image;
        }))!;
        addTearDown(shot.dispose);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: _boundary,
              child: ListingImage(
                shot: shot,
                size: device.pixels,
                headline: headline,
                subtitle: subtitle,
                laptop: device.platform == TargetPlatform.macOS,
              ),
            ),
          ),
        );

        final path = p.join(_out, device.store, device.name, "$file.png");
        await tester.runAsync(() async {
          final boundary =
              _boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          File(path)
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync(bytes!.buffer.asUint8List());
        });
        // ignore: avoid_print
        print("wrote $path");
      });
    }
  }
}
