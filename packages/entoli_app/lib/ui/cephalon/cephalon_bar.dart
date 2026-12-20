import "package:flutter/material.dart";

import "../../app/voice/voice_seat.dart";
import "../voice/voice_dock.dart";

/// The whole window while Cephalon runs: voice mode's dock, whose Done ends
/// it. What it asks is answered by speaking.
class CephalonBar extends StatelessWidget {
  const CephalonBar({super.key, required this.seated});

  final SeatedVoice seated;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: VoiceDock(seated: seated),
    ),
  );
}
