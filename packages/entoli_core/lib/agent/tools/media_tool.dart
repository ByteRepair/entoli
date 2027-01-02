import "../../model/agent_backend.dart";
import "../../model/l10n/translation.dart";
import "../../model/media_tools.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "media_call.dart";
import "reach.dart";
import "turn.dart";

/// The media tool, opened by the `media` skill: audio and video.
class MediaScope extends ToolScope {
  const MediaScope();

  @override
  String get skill => "media";

  @override
  List<AgentTool> tools(ToolOffer offer) => [MediaTool(offer)];
}

/// Probe, convert and make thumbnails of audio and video with the bundled
/// FFmpeg, in-process and with nothing to install.
class MediaTool extends MediaToolBase {
  MediaTool(super.offer);

  @override
  String get name => mediaToolName;

  @override
  ToolGroup get group => ToolGroup.media;

  @override
  bool get offered => offer.caps.media;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.workingWithMedia);

  @override
  String get description =>
      "Work with audio and video files in-process with nothing to install. "
      "Inspect a clip, convert it, or take a thumbnail frame.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": [for (final op in MediaOp.values) op.action],
        "description": "What to do with the media.",
      },
      "path": {
        "type": "string",
        "description": "The file to read: probe, convert, thumbnail.",
      },
      "output": {
        "type": "string",
        "description": "The file to write: convert, thumbnail.",
      },
      "format": {
        "type": "string",
        "description":
            "Container or format of the output, such as mp4, webm, mkv, mp3, "
            "wav, flac, ogg or gif; default follows output's extension.",
      },
      "video_codec": {
        "type": "string",
        "description": "Video codec to encode.",
      },
      "audio_codec": {
        "type": "string",
        "description": "Audio codec to encode.",
      },
      "crf": {
        "type": "integer",
        "description":
            "Quality for codecs that take it: lower is better, 18-30 typical.",
      },
      "max_width": {
        "type": "integer",
        "description": "Downscale to at most this width.",
      },
      "max_height": {
        "type": "integer",
        "description": "Downscale to at most this height.",
      },
      "start": {
        "type": "number",
        "description":
            "Start time in seconds, from the beginning of the input.",
      },
      "duration": {
        "type": "number",
        "description": "Take this many seconds from start.",
      },
      "time": {
        "type": "number",
        "description":
            "Time in seconds of the frame to take: thumbnail, default 1.",
      },
      "width": {
        "type": "integer",
        "description": "Thumbnail width; default keeps the aspect ratio.",
      },
      "height": {
        "type": "integer",
        "description": "Thumbnail height; default keeps the aspect ratio.",
      },
      "no_audio": {
        "type": "boolean",
        "description": "Drop the audio track: convert.",
      },
      "no_video": {
        "type": "boolean",
        "description": "Drop the video track: convert.",
      },
    },
    "required": ["action"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final actions = [for (final op in MediaOp.values) op.action];
    final parsed = parseAction(call, mediaToolName, actions);
    if (parsed.refusal case final refusal?) {
      yield* toolRejected(call, refusal);
      return;
    }
    final args = parsed.args;
    final action = parsed.action;
    yield toolCalled(
      call,
      argString(args, "path") ?? argString(args, "output") ?? action,
    );

    if (action == "probe") {
      final path = pathArg(args, "path", turn);
      if (path == null) {
        yield toolFailed(
          call,
          "The $mediaToolName tool needs a path to probe.",
        );
        return;
      }
      yield* runMedia(
        call: call,
        turn: turn,
        op: MediaOp.probe.op,
        args: shimArgs(args, {"path": path}),
        gatePath: path,
        writes: false,
      );
      return;
    }

    final path = pathArg(args, "path", turn);
    final output = pathArg(args, "output", turn);
    if (path == null || output == null) {
      yield toolFailed(
        call,
        "The $mediaToolName tool needs path and output to $action.",
      );
      return;
    }
    final problem = await unreachable(turn, path);
    if (problem != null) {
      yield toolFailed(call, problem);
      return;
    }
    yield* runMedia(
      call: call,
      turn: turn,
      op: MediaOp.values.byName(action).op,
      args: shimArgs(args, {"path": path, "output": output}),
      gatePath: output,
      attach: action == "thumbnail" ? 1 : null,
    );
  }
}
