import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/model_capability.dart" show LiveVideoLink;
import "package:entoli_core/model/permission.dart" show ApproveMode;

/// A driver over any chat model that reads images: it asks for a picture,
/// acts on it, and asks for the next.
CephalonDriver screenshotDriver({
  required DesktopHost host,
  required LlmClient client,
  required String model,
  required CephalonApproval approve,
  required ApproveMode Function() approveMode,
}) => throw UnimplementedError();

/// A driver over a model that watches the desktop as live video, and hears
/// the user over the same call.
CephalonDriver liveVideoDriver({
  required DesktopHost host,
  required LiveVideoLink link,
  required CephalonApproval approve,
  required ApproveMode Function() approveMode,
}) => throw UnimplementedError();
