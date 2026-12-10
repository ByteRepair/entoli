import "../../model/l10n/translation.dart";
import "../../model/tool_arg.dart";
import "../../model/web_search.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../translation.dart";
import "tool_run.dart";

/// A `websearch` or `webfetch` call: the query or URL read out of the call's
/// arguments, and what came back behind it.
abstract class WebActivity extends ToolActivity {
  const WebActivity();

  /// The argument the call names its target by.
  String get targetArg;

  /// "Searching" and "Searched", "Fetching" and "Fetched".
  (String, String) verbs(Translations tr);

  TranscriptGlyph get glyph;

  String detailTitle(Translations tr);

  (String, String) sectionLabels(Translations tr);

  String _target(Run run) =>
      stringArg(run.call?.argumentsJson, targetArg) ?? "";

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final result = run.result;
    return LabelNode(
      this,
      run,
      glyph: glyph,
      text: "${result == null ? verbs(tr).$1 : verbs(tr).$2}: ${_target(run)}",
      isError: run.failed,
      busy: run.going && result == null,
    );
  }

  @override
  ActivityDetail detail(SettingReader reader, Run run) {
    final tr = reader.tr;
    final (sent, came) = sectionLabels(tr);
    return ActivityDetail(
      title: detailTitle(tr),
      glyph: glyph,
      mono: true,
      sections: [
        DetailSection(label: sent, body: _target(run)),
        DetailSection(label: came, body: run.result?.output),
        DetailSection(
          label: tr.transcript.error,
          body: run.result?.exceptionInfo,
          isError: true,
        ),
      ],
    );
  }
}

final class WebSearchActivity extends WebActivity {
  const WebSearchActivity();

  @override
  String get tool => websearchToolName;

  @override
  String spoken(Translations tr) => tr.transcript.searchedTheWeb;

  @override
  String get targetArg => "query";

  @override
  (String, String) verbs(Translations tr) =>
      (tr.transcript.searching, tr.transcript.searched);

  @override
  TranscriptGlyph get glyph => TranscriptGlyph.search;

  @override
  String detailTitle(Translations tr) => tr.transcript.webSearch;

  @override
  (String, String) sectionLabels(Translations tr) =>
      (tr.transcript.query, tr.transcript.results);
}

final class WebFetchActivity extends WebActivity {
  const WebFetchActivity();

  @override
  String get tool => webfetchToolName;

  @override
  String spoken(Translations tr) => tr.transcript.readAPage;

  @override
  (TranscriptGlyph, String) approval(Translations tr) =>
      (TranscriptGlyph.globe, tr.transcript.fetchThisPage);

  @override
  String get targetArg => "url";

  @override
  (String, String) verbs(Translations tr) =>
      (tr.transcript.fetching, tr.transcript.fetched);

  @override
  TranscriptGlyph get glyph => TranscriptGlyph.web;

  @override
  String detailTitle(Translations tr) => tr.transcript.webFetch;

  @override
  (String, String) sectionLabels(Translations tr) =>
      (tr.transcript.url, tr.transcript.content);
}
