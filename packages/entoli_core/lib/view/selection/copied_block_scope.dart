import "package:flutter/rendering.dart";
import "package:flutter/widgets.dart";

/// Marks a block the app draws itself as code for the selection to read back,
/// with the language the markdown cannot tie to it.
class CopiedBlockScope extends SingleChildRenderObjectWidget {
  const CopiedBlockScope.code({super.key, this.language, required super.child});

  final String? language;

  @override
  RenderCopiedBlockScope createRenderObject(BuildContext context) =>
      RenderCopiedBlockScope(language);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderCopiedBlockScope renderObject,
  ) => renderObject.language = language;
}

class RenderCopiedBlockScope extends RenderProxyBox {
  RenderCopiedBlockScope(this.language);

  String? language;
}
