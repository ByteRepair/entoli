import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/formatting.dart" show safeCut;
import "../../model/l10n/translation.dart";
import "../../model/models.dart" show ToolResult;
import "../../model/shell.dart" show ShellResult;
import "../../model/tool_arg.dart" show decodeArgs;
import "../approval_gate.dart" show GateOutcome;
import "../llm/llm_client.dart";
import "../tool_outcome.dart" show toolRan;
import "../tools/agent_tool.dart";
import "../tools/turn.dart";
import "integration_kind.dart";
import "integration_settings.dart";
import "tool_answer.dart";
import "tool_args.dart";

export "integration_kind.dart";
export "integration_settings.dart";
export "picked_folders.dart";
export "tool_args.dart";

/// What the operating system lets the app reach of an integration.
enum IntegrationAccess {
  granted,

  /// Never asked, or asked and dismissed: asking again shows the prompt.
  notAsked,

  /// Refused in a way only the system's settings can undo.
  denied,

  /// Given only in the system's settings, which no prompt asks for: macOS's
  /// Full Disk Access, Android's notification access.
  inSettings,

  /// Out of the user's hands: parental controls or device management.
  restricted,

  /// Its settings are not filled in: an account to sign in to, under the
  /// pencil beside its switch.
  unset,
}

/// Something on the device the agent may reach — the location, the
/// calendar — and the tools it reaches it with. The domain subclass
/// (`LocationIntegration`) declares what the integration does and builds the
/// tools once over it; each platform's subclass implements the data and the
/// permission calls and nothing else, so two platforms cannot disagree about
/// what a tool means.
///
/// An integration may have [children], its sub-integrations: each has a kind
/// whose parent is this one's, a switch and a permission of its own, and
/// works only while this one does.
abstract class Integration implements ToolSource {
  IntegrationKind get kind;

  /// Where what the user sees about this device's implementation differs
  /// from the kind's: an approximate source says so.
  Phrase get description => kind.description;

  /// The sub-integrations this device implements.
  List<Integration> get children => const [];

  /// Whether this device has what the integration reaches: a mail account
  /// to draft from, Evolution's calendar server. One that has not is not
  /// listed, rather than offered and failing.
  Future<bool> available() async => true;

  /// Whether all this holds is the user's own or the device's, as their
  /// location is. What is not reaches the model marked untrusted.
  bool get trusted => false;

  Future<IntegrationAccess> access();

  /// Shows the system's prompt where it still will, and answers what the
  /// user picked.
  Future<IntegrationAccess> requestAccess();

  /// Opens the system's settings at this app, where a denied permission is
  /// given back.
  Future<void> openSystemSettings();

  /// What the user fills in for it, under the pencil beside its switch.
  List<IntegrationField> get fields => const [];

  /// What the user set for [fields], the secrets among them: handed over by
  /// `DeviceIntegrations` before anything is asked of this integration, and
  /// again on each save.
  SettingsDocument settings = SettingsDocument(root: true);

  /// Puts [values] to work before they are saved, signing in with them,
  /// and throws what the user is told where they do not work.
  Future<void> checkSettings(SettingsDocument values) async {}
}

/// An integration reached with what the user filled in rather than through
/// the system: no permission to ask for, and [IntegrationAccess.unset] until
/// every field it needs is filled.
mixin NeedsSettings on Integration {
  @override
  Future<IntegrationAccess> access() async =>
      fields.every((field) => field.filledIn(settings))
      ? IntegrationAccess.granted
      : IntegrationAccess.unset;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}
}

/// The tools of the device's integrations whose kinds name [skill], which for
/// null are those shown from the start.
List<AgentTool> integrationTools(ToolOffer offer, {required String? skill}) => [
  for (final integration in offer.integrations.cast<Integration>())
    if (integration.kind.skill == skill) ...integration.tools(offer),
];

/// The tools that [skill] opens: an integration's and its sub-integrations'.
class IntegrationScope extends ToolScope {
  const IntegrationScope(this.skill);

  @override
  final String skill;

  @override
  List<AgentTool> tools(ToolOffer offer) =>
      integrationTools(offer, skill: skill);
}

/// A tool of an integration. It is granted by the integration's id rather
/// than its own, so an agent's editor has one switch per integration, and
/// it is on for an agent with no `tools:` list: switching an integration on
/// is the consent, and the user expects it to work. A sub-integration's tool
/// needs its parents granted too, as the editor draws it.
abstract class IntegrationTool extends AgentTool {
  IntegrationTool(super.offer);

  Integration get integration;

  @override
  String get id => integration.kind.id;

  @override
  ToolGroup get group => ToolGroup.integrations;

  @override
  bool get offered => offer.caps.integrations;

  @override
  bool get handed =>
      offered &&
      integration.kind.grantedBy(
        (id) => offer.agent.offers(id, byDefault: onByDefault),
      );
}

/// An integration's tool whose work is one call: the arguments read into an
/// [R], the work done in the turn it runs in, and its answer handed back as
/// JSON. One that [changes] something goes through the turn's approval gate
/// first, the banner showing [describe]'s words; reading is not gated,
/// switching the integration on having been the consent.
///
/// An answer with more to it than its data, such as a card the chat draws
/// beside the call, is an [ToolAnswer].
///
/// Most tools need nothing of the turn and are an [IntegrationCallTool];
/// one that copies a file into the workspace needs its paths.
abstract class IntegrationTurnTool<R> extends IntegrationTool {
  IntegrationTurnTool(super.offer);

  /// Whether a call changes something on the device, and so is gated.
  bool get changes => false;

  /// What the model is told when the work throws, before the reason.
  String get failure;

  /// The call's arguments, or a [ToolArgError] the model reads.
  R parse(ToolArgs args);

  /// What the transcript and the approval banner say the call does, or null
  /// for the tool's name alone. Asynchronous, so a change to something named
  /// by id can say what it is: the user approves a title, not an id.
  Future<String?> describe(R request) async => null;

  /// The work, in [turn]. Its answer is sent as JSON, a string as it is.
  Future<Object?> performIn(Turn turn, R request);

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final R request;
    final String? described;
    try {
      request = parse(ToolArgs(decodeArgs(call.argumentsJson) ?? const {}));
      described = await describe(request);
    } on ToolArgError catch (e) {
      yield* toolRejected(call, e.message);
      return;
    } catch (e) {
      yield* toolRejected(call, "$failure: $e");
      return;
    }
    yield toolCalled(call, described);
    ToolAnswer? answer;
    Future<ShellResult> act() async {
      try {
        final given = answer = ToolAnswer.of(await performIn(turn, request));
        return ShellResult(returnCode: 0, output: given.output);
      } on ToolArgError catch (e) {
        return ShellResult.failed(e.message);
      } catch (e) {
        return ShellResult.failed("$failure: $e");
      }
    }

    ToolResultEvent resultEvent(ToolResult result) => ToolResultEvent(
      answer?.beside(result, trusted: integration.trusted) ?? result,
    );

    if (!changes) {
      yield resultEvent(toolRan(call, await act()));
      return;
    }
    final outcome = GateOutcome();
    yield* turn.gate.decide(
      described == null ? call : _judged(call, described),
      name,
      act,
      outcome,
      argumentsText: described,
    );
    yield resultEvent(outcome.resultOf(call));
  }

  /// [call] as the classifier reads it: [described] first, since an id says
  /// nothing of what it names. Other people's titles are quoted in it, so it
  /// is named untrusted, and cut so a long one cannot crowd the rest out.
  static LlmToolCall _judged(LlmToolCall call, String described) => LlmToolCall(
    id: call.id,
    name: call.name,
    argumentsJson: jsonEncode({
      "untrusted_description": safeCut(described, 300),
      "arguments": decodeArgs(call.argumentsJson),
    }),
  );
}

/// An integration's tool whose work needs nothing of the turn it runs in.
abstract class IntegrationCallTool<R> extends IntegrationTurnTool<R> {
  IntegrationCallTool(super.offer);

  /// The work. Its answer is sent as JSON, a string as it is.
  Future<Object?> perform(R request);

  @override
  Future<Object?> performIn(Turn turn, R request) => perform(request);
}

/// An integration's tool that reads, and takes no arguments.
abstract class IntegrationReadTool extends IntegrationCallTool<void> {
  IntegrationReadTool(super.offer);

  @override
  Map<String, dynamic> get schema => const {"type": "object", "properties": {}};

  @override
  void parse(ToolArgs args) {}
}

/// An integration no system permission stands in front of: switching it on
/// is the consent.
mixin NeedsNoPermission on Integration {
  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}
}
