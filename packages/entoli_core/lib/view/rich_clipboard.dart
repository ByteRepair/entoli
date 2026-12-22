/// The clipboard with formatting. Flutter's `Clipboard` writes plain text
/// only, so this writes an HTML entry beside the text through the runner's
/// channel, and plain text wherever it does not answer.
library;

import "package:flutter/services.dart";

import "../model/log.dart";
import "../transcript/clipboard_content.dart";
export "../transcript/clipboard_content.dart";

const _channel = MethodChannel("agent_chat/clipboard");

Future<void> writeClipboard(ClipboardContent content) async {
  final html = content.html;
  if (html != null) {
    try {
      await _channel.invokeMethod<void>("setHtml", {
        "plain": content.plain,
        "html": html,
      });
      return;
    } on MissingPluginException catch (_) {
      // A runner without the channel, and the tests: the text is still a
      // copy.
    } on PlatformException catch (e) {
      logFailure("clipboard", "rich copy refused, copying text", e);
    }
  }
  await Clipboard.setData(ClipboardData(text: content.plain));
}
