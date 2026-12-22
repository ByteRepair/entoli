import "../../model/l10n/translation.dart";
import "../../model/log.dart";
import "../../model/agent_backend.dart";
import "../../model/cards/search_results.dart";
import "../../model/models.dart" show ToolResult;
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../../model/web_search.dart";
import "../approval_gate.dart";
import "../llm/llm_client.dart";
import "../templates.dart" show systemProse;
import "agent_tool.dart";
import "browser_tools.dart" show BrowserScope, BrowserTool;
import "skill_tool.dart";
import "turn.dart";
import "../tool_outcome.dart";

/// Search the web via DuckDuckGo Lite — no API key. Read-only, so no approval.
class WebSearchTool extends AgentTool {
  WebSearchTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.web;

  @override
  String get name => websearchToolName;

  @override
  bool get offered => offer.caps.webSearch;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.searchingTheWeb);

  /// Said for both where both are handed; [WebFetchTool] says its own
  /// otherwise.
  @override
  String get fragment =>
      "`$websearchToolName` to search the web{{#$webfetchToolName}}, "
      "`$webfetchToolName` to read a page{{/$webfetchToolName}}";

  @override
  String get section => systemProse("websearch");

  @override
  String get description =>
      "Search the web. Returns up to 10 results with "
      "titles, URLs, and snippets. Use it to find sources, check facts, or "
      "discover what is out there.{{#$webfetchToolName}} Extract URLs from the "
      "results and pass them to `$webfetchToolName` to read the full "
      "page.{{/$webfetchToolName}}";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "query": {"type": "string", "description": "The search query."},
    },
    "required": ["query"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final query = stringArg(call.argumentsJson, "query");
    if (query == null) {
      yield* toolRejected(
        call,
        'The $websearchToolName tool takes {"query": "..."}.',
      );
      return;
    }
    yield toolCalled(call, query);
    final found = await turn.webSearch!.search(query);
    if (found.failed) {
      yield ToolResultEvent(await _inBrowser(call, turn, query, found.worded));
      return;
    }
    final card = found.hits.isEmpty
        ? null
        : SearchResults(query: query, hits: found.hits).card;
    yield ToolResultEvent(
      toolRan(call, found.worded, card: card).copyWith(untrusted: true),
    );
  }

  /// The same search run in the agent's browser, where a direct request was
  /// refused: DuckDuckGo answers a client it takes for a bot with a 202 and no
  /// results, and the search is not gated as a navigation of its own would be.
  Future<ToolResult> _inBrowser(
    LlmToolCall call,
    Turn turn,
    String query,
    ShellResult failed,
  ) async {
    final refused = toolRan(call, failed);
    final tab = turn.browser;
    final page = turn.webSearch!.searchPageUrl(query);
    if (!offer.caps.browser ||
        tab == null ||
        tab.hold.value != null ||
        page == null) {
      return refused;
    }
    try {
      await tab.goto(page.toString());
      final text = await tab.pageText();
      if (text.trim().isEmpty) return refused;
      final ran = toolRan(call, ShellResult(returnCode: 0, output: text));
      final note =
          "${failed.exceptionInfo ?? "The search was refused."} It was run in "
          "your browser instead, which is now on the results page.";
      return BrowserTool.page(turn, ran.copyWith(notes: [note])).result;
    } on Object catch (e) {
      logFailure("websearch", "the browser fallback failed", e);
      return refused;
    }
  }
}

/// Fetch a URL and return its text content with markup stripped; the network
/// rules answer for it, as for a `curl` or `wget` in a command.
class WebFetchTool extends AgentTool {
  WebFetchTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.web;

  @override
  String get name => webfetchToolName;

  @override
  bool get offered => offer.caps.webSearch;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.fetchingAPage);

  @override
  String get description =>
      "Fetch a web page and return its text content. "
      "HTML is stripped to readable text, so what you get is the page's words "
      "rather than its markup. Use it to read a source in full"
      "{{#$websearchToolName}} after `$websearchToolName` found "
      "it{{/$websearchToolName}}, or any URL you need the content of.";

  @override
  String? get fragment =>
      WebSearchTool(offer).handed ? null : "`$webfetchToolName` to read a page";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "url": {"type": "string", "description": "The URL to fetch."},
    },
    "required": ["url"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final url = stringArg(call.argumentsJson, "url");
    if (url == null) {
      yield* toolRejected(
        call,
        'The $webfetchToolName tool takes {"url": "..."}.',
      );
      return;
    }
    yield toolCalled(call, url);
    final outcome = GateOutcome();
    yield* turn.gate.decide(
      call,
      webfetchToolName,
      () => turn.webSearch!.fetch(url),
      outcome,
      argumentsText: url,
      ruleSubject: url,
    );
    final result = outcome.resultOf(call);
    yield ToolResultEvent(
      result.copyWith(untrusted: true, notes: [?_browserHint(result)]),
    );
  }

  /// A fetch that met a wall a browser gets past: a refusal, a challenge, or
  /// a page that is nothing until its script runs.
  String? _browserHint(ToolResult result) {
    const browser = BrowserScope();
    if (!SkillTool(offer).reaches(browser)) return null;
    final text = "${result.output}\n${result.exceptionInfo ?? ""}";
    final walled =
        RegExp(r"HTTP (401|403|429|503)\b").hasMatch(text) ||
        result.output == "The page has no readable text content." ||
        RegExp(
          r"enable javascript|just a moment|verify you are human|captcha",
          caseSensitive: false,
        ).hasMatch(text.length > 3000 ? text.substring(0, 3000) : text);
    return walled
        ? "This page may need a real browser: use the `${browser.skill}` "
              "skill's tools on the same URL."
        : null;
  }
}
