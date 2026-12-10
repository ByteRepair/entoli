import "../translation.dart";

import "common.dart";
import "model.dart";
import "transcript.dart";
import "view.dart";

/// The core's words in Greek, a constant so that a phrase in
/// two of its files does not compile.
const Catalogue coreGreek = {
  ...greekCommon,
  ...greekTranscript,
  ...greekView,
  ...greekModel,
};
