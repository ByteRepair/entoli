import "../models.dart" show ToolCard;
import "../plan.dart";
import "card_data.dart";

/// The plan as it stood when `present_plan` put it to the user: a snapshot of
/// `PLAN.md`, so editing the file later leaves what was presented as it was.
class PlanCard extends CardData {
  PlanCard({required this.title, required this.plan}) : super(kindName, schema);

  static const kindName = "entoli.plan";

  static const schema = 1;

  /// The title the model gave it; null where it gave none.
  final String? title;

  /// `PLAN.md` as it was read, in markdown.
  final String plan;

  /// [plan] parsed once, so each reader does not walk the markdown again.
  late final PlanDocument document = PlanDocument(plan);

  @override
  Map<String, Object?> toJson() => {"title": ?title, "plan": plan};

  static PlanCard? from(ToolCard card) => readCard(
    card,
    kindName,
    schema,
    (json) =>
        PlanCard(title: json["title"] as String?, plan: json["plan"] as String),
  );
}
