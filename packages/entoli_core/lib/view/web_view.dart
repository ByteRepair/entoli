import "package:flutter/widgets.dart";

abstract interface class WebView {
  /// [url] with scripts on; back goes back through the page's own history
  /// before it leaves. [onNavigated] hears each place the page lands, a
  /// rewritten address included, and that page's title.
  Widget view({
    required Uri url,
    void Function(Uri url, String? title)? onNavigated,
  });
}
