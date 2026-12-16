import "package:flutter/material.dart";

import "../../app/model_trait.dart";

/// How a trait is drawn, on a filter chip and on a tag.
extension ModelTraitLook on ModelTrait {
  IconData get icon => switch (this) {
    ModelTrait.reasoning => Icons.psychology_alt_outlined,
    ModelTrait.seesImages => Icons.image_search,
    ModelTrait.makesImages => Icons.brush_outlined,
    ModelTrait.transcribes => Icons.hearing,
    ModelTrait.speaks => Icons.record_voice_over_outlined,
    ModelTrait.converses => Icons.graphic_eq,
  };
}
