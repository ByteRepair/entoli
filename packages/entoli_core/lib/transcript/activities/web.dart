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
  (Phrase, Phrase) get verbs;

  TranscriptGlyph get glyph;

  Phrase get detailTitle;

  (Phrase, Phrase) get sectionLabels;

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
      text:
          "${(result == null ? verbs.$1 : verbs.$2).said(tr)}: ${_target(run)}",
      isError: run.failed,
      busy: run.going && result == null,
    );
  }

  @override
  ActivityDetail detail(SettingReader reader, Run run) => ActivityDetail(
    title: detailTitle.said(reader.tr),
    glyph: glyph,
    mono: true,
    sections: [
      DetailSection(
        label: (sectionLabels.$1).said(reader.tr),
        body: _target(run),
      ),
      DetailSection(
        label: (sectionLabels.$2).said(reader.tr),
        body: run.result?.output,
      ),
      DetailSection(
        label: reader.tr.transcript.error,
        body: run.result?.exceptionInfo,
        isError: true,
      ),
    ],
  );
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
  (Phrase, Phrase) get verbs => (
    Phrase((tr) => tr.transcript.searching),
    Phrase((tr) => tr.transcript.searched),
  );

  @override
  TranscriptGlyph get glyph => TranscriptGlyph.search;

  @override
  Phrase get detailTitle => Phrase((tr) => tr.transcript.webSearch);

  @override
  (Phrase, Phrase) get sectionLabels => (
    Phrase((tr) => tr.transcript.query),
    Phrase((tr) => tr.transcript.results),
  );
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
  (Phrase, Phrase) get verbs => (
    Phrase((tr) => tr.transcript.fetching),
    Phrase((tr) => tr.transcript.fetched),
  );

  @override
  TranscriptGlyph get glyph => TranscriptGlyph.web;

  @override
  Phrase get detailTitle => Phrase((tr) => tr.transcript.webFetch);

  @override
  (Phrase, Phrase) get sectionLabels => (
    Phrase((tr) => tr.transcript.url),
    Phrase((tr) => tr.transcript.content),
  );
}
