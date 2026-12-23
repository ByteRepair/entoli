/// One chat tab's demand and when it was last used on the awake clock.
class TabDemand {
  TabDemand(this.lastUsed);

  Duration lastUsed;
  int calls = 0;
  int turns = 0;
  int viewers = 0;

  bool get held => calls > 0 || turns > 0 || viewers > 0;

  void touch(Duration now) => lastUsed = now;

  /// Time left before this tab may be reclaimed, or null while something holds
  /// it or it is never reclaimed.
  Duration? remaining(Duration now, Duration? idle) {
    if (held || idle == null) return null;
    final left = idle - (now - lastUsed);
    return left.isNegative ? Duration.zero : left;
  }

  bool expired(Duration now, Duration idle) =>
      remaining(now, idle) == Duration.zero;
}
