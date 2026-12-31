/// The tutorial's words. A front end supplies its own translations; the
/// defaults are English for tests and a host with no localisation, and match
/// the rows `packages/entoli_app/l10n/en.csv` holds.
class TutorialCopy {
  const TutorialCopy({
    this.previous = "Previous",
    this.next = "Next",
    this.finish = "Finish",
    this.skip = "Skip tutorial",
    this.skipTitle = "Are you sure you want to skip the tutorial?",
    this.skipBody = "It's brief and shows how to use Entoli.",
    this.skipReplay =
        "If you want to replay this go to Settings > Welcome > Take the "
        "Welcome Tour",
    this.cancel = "Cancel",
    this.skipConfirm = "Skip",
    this.progress = _progress,
  });

  static String _progress(int chapter, int chapters) =>
      "Step $chapter of $chapters";

  final String previous;
  final String next;

  /// What the forward button says on the last step, which ends the tutorial.
  final String finish;
  final String skip;
  final String skipTitle;
  final String skipBody;
  final String skipReplay;
  final String cancel;
  final String skipConfirm;

  /// Where the tutorial is, from the 1-based chapter and the chapter count.
  final String Function(int chapter, int chapters) progress;
}
