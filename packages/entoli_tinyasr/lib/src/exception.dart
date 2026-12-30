/// A call the library refused, with the reason it gave.
class TinyAsrException implements Exception {
  const TinyAsrException(this.message);
  final String message;

  @override
  String toString() => message;
}
