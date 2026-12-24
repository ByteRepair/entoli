import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../transcript/handoff.dart" show linkOpenerProvider;

/// Opens [href] through the host's link opener; a target that is not a URI is
/// ignored.
void openMarkdownLink(BuildContext context, String href) {
  final uri = Uri.tryParse(href);
  if (uri == null) return;
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(linkOpenerProvider).open(context, uri);
}
