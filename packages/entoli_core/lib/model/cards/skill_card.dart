import "card_script.dart";
import "layout.dart";

/// One card a skill ships: its `ui/<name>.xml` layout, and its
/// `ui/<name>.lua` script where it is dynamic. Both travel on every card it
/// shows, so the card draws and moves wherever the log goes.
final class SkillCard {
  const SkillCard(this.layout, {this.script});

  final String layout;
  final String? script;

  /// What would keep it from drawing or moving, each naming its file, the
  /// card being [name].
  List<String> problems(String name) {
    final xml = "ui/$name.xml";
    final lua = "ui/$name.lua";
    final layoutProblems = CardLayout.problemsOf(layout);
    return [
      for (final problem in layoutProblems) "$xml: $problem",
      if (script case final script?)
        for (final problem in CardScript.problemsOf(script)) "$lua: $problem"
      else if (layoutProblems.isEmpty &&
          CardLayout.parse(layout).events.isNotEmpty)
        "$xml: has buttons, so it needs $lua",
    ];
  }

  Map<String, dynamic> toJson() => {"layout": layout, "script": ?script};

  factory SkillCard.fromJson(Map<String, dynamic> json) =>
      SkillCard(json["layout"] as String, script: json["script"] as String?);
}
