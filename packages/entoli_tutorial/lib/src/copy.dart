/// The tutorial's words. A front end supplies its own translations; the
/// defaults are English for tests and a host with no localisation.
class TutorialCopy {
  const TutorialCopy({
    this.previous = "Previous",
    this.next = "Next",
    this.skip = "Skip tutorial",
    this.skipTitle = "Are you sure you want to skip the tutorial?",
    this.skipBody = "It's brief and shows how to use Entoli.",
    this.skipReplay =
        "If you want to replay this go to Settings > Welcome > Take the "
        "Welcome Tour",
    this.cancel = "Cancel",
    this.skipConfirm = "Skip",
  });

  final String previous;
  final String next;
  final String skip;
  final String skipTitle;
  final String skipBody;
  final String skipReplay;
  final String cancel;
  final String skipConfirm;
}
