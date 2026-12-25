import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/l10n/translation.dart";
import "../../model/media_tools.dart";
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "media_call.dart";
import "turn.dart";

/// The media tool, opened by the `media` skill: audio and video.
class MediaScope extends ToolScope {
  const MediaScope();

  @override
  String get skill => "media";

  @override
  List<AgentTool> tools(ToolOffer offer) => [MediaTool(offer)];
}

/// Probe, convert, extract audio, make thumbnails and concatenate media with
/// the bundled FFmpeg, in-process and with nothing to install.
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
  MediaPorts? portOf(Turn turn) => turn.mediaTools;

  @override
  String get description =>
      "Work with audio and video files. Runs in-process with nothing to "
      "install. Actions: probe (duration, streams, codecs, dimensions, fps, "
      "bitrate), convert (change container, codec, size, frame rate, quality, "
      "trim start and duration), extract_audio (audio track to a file), "
      "thumbnail (one frame at a time to an image), concat (join files in "
      "order). The bundled FFmpeg has no GPL codecs: it decodes H.264, HEVC "
      "and VP8/VP9, and encodes MPEG-4, MPEG-2, GIF and MJPEG video, AAC, "
      "Opus, FLAC, MP2, AC-3 and PCM audio, plus H.264/HEVC through "
      "VideoToolbox on Apple platforms. It has no x264/x265 and no MP3 "
      "encoder; a codec it lacks is refused with the list it has.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": ["probe", "convert", "extract_audio", "thumbnail", "concat"],
        "description": "What to do with the media.",
      },
      "path": {
        "type": "string",
        "description":
            "The file to read: probe, convert, extract_audio, thumbnail.",
      },
      "inputs": {
        "type": "array",
        "items": {"type": "string"},
        "description": "The files to join, in order: concat.",
      },
      "output": {
        "type": "string",
        "description":
            "The file to write: convert, extract_audio, thumbnail, concat.",
      },
      "format": {
        "type": "string",
        "description":
            "Container or format of the output, such as mp4, webm, mkv, mp3, "
            "wav, flac, ogg or gif; default follows output's extension.",
      },
      "video_codec": {
        "type": "string",
        "description":
            "Video codec, such as mpeg4, libvpx-vp9, gif or h264_videotoolbox.",
      },
      "audio_codec": {
        "type": "string",
        "description": "Audio codec, such as aac, opus, flac or pcm_s16le.",
      },
      "crf": {
        "type": "integer",
        "description":
            "Quality for codecs that take it: lower is better, 18-30 typical.",
      },
      "video_bitrate": {
        "type": "string",
        "description": "Video bitrate such as \"2M\"; overrides crf where set.",
      },
      "audio_bitrate": {
        "type": "string",
        "description": "Audio bitrate such as \"128k\".",
      },
      "max_width": {
        "type": "integer",
        "description": "Downscale to at most this width.",
      },
      "max_height": {
        "type": "integer",
        "description": "Downscale to at most this height.",
      },
      "fps": {"type": "number", "description": "Output frame rate."},
      "sample_rate": {
        "type": "integer",
        "description": "Output audio sample rate in Hz.",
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
    final args = decodeArgs(call.argumentsJson);
    final action = stringArg(call.argumentsJson, "action");
    const actions = {
      "probe",
      "convert",
      "extract_audio",
      "thumbnail",
      "concat",
    };
    if (args == null || action == null || !actions.contains(action)) {
      yield* toolRejected(
        call,
        'The $mediaToolName tool takes {"action": one of '
        '${actions.map((a) => '"$a"').join(", ")}, ...}.',
      );
      return;
    }
    yield toolCalled(
      call,
      stringArg(call.argumentsJson, "path") ??
          stringArg(call.argumentsJson, "output") ??
          action,
    );

    Future<String> word(Object? result) async =>
        const JsonEncoder.withIndent("  ").convert(result);

    Future<String?> unreachableAll(List<String> paths) async {
      for (final path in paths) {
        final problem = await unreachable(turn, path);
        if (problem != null) return problem;
      }
      return null;
    }

    if (action == "probe") {
      final path = pathArg(call, "path", turn);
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
        args: {"path": path},
        gatePath: path,
        word: word,
      );
      return;
    }

    if (action == "concat") {
      final inputs = [
        for (final raw in _stringList(args["inputs"]) ?? const <String>[])
          turn.resolvePath(raw),
      ];
      final output = pathArg(call, "output", turn);
      if (inputs.length < 2 || output == null) {
        yield toolFailed(
          call,
          "The $mediaToolName tool needs inputs (two or more files) and an "
          "output to concat.",
        );
        return;
      }
      final problem = await unreachableAll(inputs);
      if (problem != null) {
        yield toolFailed(call, problem);
        return;
      }
      yield* runMedia(
        call: call,
        turn: turn,
        op: MediaOp.concat.op,
        args: {..._options(args), "inputs": inputs, "output": output},
        gatePath: output,
        ruleSubject: output,
        word: word,
      );
      return;
    }

    final path = pathArg(call, "path", turn);
    final output = pathArg(call, "output", turn);
    if (path == null || output == null) {
      yield toolFailed(
        call,
        "The $mediaToolName tool needs path and output to $action.",
      );
      return;
    }
    final problem = await unreachableAll([path]);
    if (problem != null) {
      yield toolFailed(call, problem);
      return;
    }
    final op = switch (action) {
      "convert" => MediaOp.convert.op,
      "extract_audio" => MediaOp.extractAudio.op,
      _ => MediaOp.thumbnail.op,
    };
    yield* runMedia(
      call: call,
      turn: turn,
      op: op,
      args: {..._options(args), "path": path, "output": output},
      gatePath: output,
      ruleSubject: output,
      word: word,
      attach: action == "thumbnail"
          ? (result) => [
              for (final file in filesOf(result))
                if (file.endsWith(".png") ||
                    file.endsWith(".jpg") ||
                    file.endsWith(".jpeg"))
                  file,
            ]
          : null,
    );
  }
}

/// The arguments the shim understands, leaving out the tool's own control
/// fields and anything the model did not set.
Map<String, Object?> _options(Map<String, dynamic> args) => {
  for (final MapEntry(:key, :value) in args.entries)
    if (!const {
      "action",
      "path",
      "inputs",
      "output",
      "description",
    }.contains(key))
      key: value,
};

List<String>? _stringList(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is String && item.isNotEmpty) item,
      ]
    : null;
