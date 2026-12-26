import "agenda_card.dart";
import "card_renderer.dart";
import "countdown_card.dart";
import "forecast_card.dart";
import "mcp_setup_card.dart";
import "plan_card.dart";
import "search_card.dart";

/// The cards the app ships, one renderer per kind its own tools write.
class FirstPartyCards implements CardSource {
  const FirstPartyCards();

  @override
  List<CardRenderer> get renderers => const [
    AgendaRenderer(),
    CountdownRenderer(),
    ForecastRenderer(),
    McpSetupRenderer(),
    PlanRenderer(),
    SearchRenderer(),
  ];
}
