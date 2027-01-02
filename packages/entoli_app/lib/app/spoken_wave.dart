import "dart:typed_data";

/// How loud each stretch of a message was as it was heard: the shape the read
/// aloud bar draws. The message is cut into [marks] stretches, each the mean
/// loudness heard while reading was in it; a stretch heard again is heard anew.
class SpokenWave {
  SpokenWave({this.marks = 240});

  final int marks;

  late final _sum = Float64List(marks);
  late final _count = Int32List(marks);

  /// The stretch last heard in, null after a jump: what lies between it and
  /// the next was skipped, not heard.
  int? _at;

  /// Reports come a few times a second, so a short message crosses several
  /// stretches between two of them; further than this is a seek.
  int get _stride => marks ~/ 8;

  /// [loudness] was heard at [share] of the message.
  void hear(double share, double loudness) {
    final at = (share * marks).floor().clamp(0, marks - 1);
    final from = _at;
    if (from != at) {
      final crossed = from != null && from < at && at - from <= _stride;
      for (var i = crossed ? from + 1 : at; i <= at; i++) {
        _sum[i] = 0;
        _count[i] = 0;
        if (i < at) _add(i, loudness);
      }
    }
    _add(at, loudness);
    _at = at;
  }

  void _add(int at, double loudness) {
    _sum[at] += loudness;
    _count[at]++;
  }

  /// Reading goes on from somewhere else.
  void jumped() => _at = null;

  void clear() {
    _sum.fillRange(0, marks, 0);
    _count.fillRange(0, marks, 0);
    _at = null;
  }

  /// Each stretch's loudness, 0 to 1, null where nothing has been heard yet.
  List<double?> get heights => [
    for (var i = 0; i < marks; i++) _count[i] == 0 ? null : _sum[i] / _count[i],
  ];
}
