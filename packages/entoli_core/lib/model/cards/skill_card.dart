import "dart:typed_data";

import "card_image.dart";
import "card_script.dart";
import "layout.dart";

/// One card a skill ships: its `ui/<name>.xml` layout, and its
/// `ui/<name>.lua` script where it is dynamic. Both travel on every card it
/// shows, so the card draws and moves wherever the log goes. Its [images],
/// the skill's files its `<img>`s name by their `src`, do not: a shown card
/// copies them into the chat's `resources/`, so they stay off the log and
/// out of [toJson].
final class SkillCard {
  const SkillCard(this.layout, {this.script, this.images = const {}});

  final String layout;
  final String? script;
  final Map<String, Uint8List> images;

  /// What would keep it from drawing or moving, each naming its file, the
  /// card being [name].
  List<String> problems(String name) {
    final xml = "ui/$name.xml";
    final lua = "ui/$name.lua";
    List<String> layoutProblems;
    try {
      layoutProblems = [
        for (final src in CardLayout.parse(layout).skillImages)
          ?_imageProblem(src),
      ];
    } on LayoutError catch (e) {
      layoutProblems = e.problems;
    }
    return [
      for (final problem in layoutProblems) "$xml: $problem",
      if (script case final script?)
        for (final problem in CardScript.problemsOf(script)) "$lua: $problem",
    ];
  }

  String? _imageProblem(String src) => switch (images[src]) {
    null => "src=\"$src\" is not a file in the skill",
    final bytes when cardImageType(bytes) == null =>
      "src=\"$src\" is not a PNG, GIF, JPEG or WebP image",
    _ => null,
  };

  Map<String, dynamic> toJson() => {"layout": layout, "script": ?script};

  factory SkillCard.fromJson(Map<String, dynamic> json) =>
      SkillCard(json["layout"] as String, script: json["script"] as String?);
}
