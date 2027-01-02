import "dart:typed_data";

import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../transcript/host.dart" show transcriptHostProvider;

/// Where a skill card's `<img>`s are read from, by `src` as filled in. Null
/// bytes draw nothing in the image's place.
abstract class CardImages {
  const CardImages();

  static const none = SkillCardImages({});

  AsyncValue<Uint8List?> watch(WidgetRef ref, String src);

  /// The images of the card drawn under [context].
  static CardImages of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardImagesScope>()?.images ??
      none;
}

/// A shown card's: attachments of [chatId], read back through the host, so a
/// mirror fetches them and a shared chat reads them from its attachments.
final class ChatCardImages extends CardImages {
  const ChatCardImages(this.chatId, this.resources);

  final String chatId;

  /// Each `src` to its resource, the card's `ToolCard.images`.
  final Map<String, String> resources;

  @override
  AsyncValue<Uint8List?> watch(WidgetRef ref, String src) =>
      switch (resources[src]) {
        final resource? => ref.watch(
          ref.read(transcriptHostProvider).resource(chatId, resource),
        ),
        null => const AsyncData(null),
      };
}

/// A skill's own files, for a card drawn on its page before any chat has
/// shown it.
final class SkillCardImages extends CardImages {
  const SkillCardImages(this.files);

  final Map<String, Uint8List> files;

  @override
  AsyncValue<Uint8List?> watch(WidgetRef ref, String src) =>
      AsyncData(files[src]);
}

class CardImagesScope extends InheritedWidget {
  const CardImagesScope({
    super.key,
    required this.images,
    required super.child,
  });

  final CardImages images;

  @override
  bool updateShouldNotify(CardImagesScope old) => images != old.images;
}
