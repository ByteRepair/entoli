import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;
import "package:entoli_core/model/permission.dart" show ApproveMode;

import "../executor.dart";
import "live_video_driver.dart";
import "screenshot_driver.dart";

/// A driver over any chat model that reads images: it asks for a picture,
/// acts on it, and asks for the next.
CephalonDriver screenshotDriver({
  required DesktopHost host,
  required LlmClient client,
  required String model,
  required CephalonApproval approve,
  required ApproveMode Function() approveMode,
}) => ScreenshotDriver(
  host: host,
  client: client,
  model: model,
  executor: CephalonExecutor(host, approve: approve, approveMode: approveMode),
);

/// A driver over a model that watches the desktop as live video, and hears
/// the user over the same call.
CephalonDriver liveVideoDriver({
  required DesktopHost host,
  required LiveVideoLink link,
  required CephalonApproval approve,
  required ApproveMode Function() approveMode,
}) => LiveVideoDriver(
  host: host,
  link: link,
  executor: CephalonExecutor(host, approve: approve, approveMode: approveMode),
);
