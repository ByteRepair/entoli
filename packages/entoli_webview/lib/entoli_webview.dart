import "dart:async";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/web_view.dart";
import "package:flutter/material.dart";
import "package:webview_flutter/webview_flutter.dart";
import "package:webview_flutter_android/webview_flutter_android.dart";

class PluginWebView implements WebView {
  const PluginWebView();

  @override
  Widget view({
    required Uri url,
    void Function(Uri url, String? title)? onNavigated,
  }) => _WebPageView(url: url, onNavigated: onNavigated);
}

class _WebPageView extends StatefulWidget {
  const _WebPageView({required this.url, this.onNavigated});

  final Uri url;
  final void Function(Uri url, String? title)? onNavigated;

  @override
  State<_WebPageView> createState() => _WebPageViewState();
}

class _WebPageViewState extends State<_WebPageView> {
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (url) async {
          final back = await _controller.canGoBack();
          if (mounted && back != _canGoBack) setState(() => _canGoBack = back);
          await _said(url);
        },
        // A page that rewrites its address without loading is somewhere new.
        onUrlChange: (change) => _said(change.url),
        onWebResourceError: _failed,
      ),
    )
    ..loadRequest(widget.url);
  var _canGoBack = false;

  /// The main frame's failed load, drawn over the view: WebKit otherwise
  /// leaves a blank page that still scrolls.
  WebResourceError? _failure;

  void _failed(WebResourceError error) {
    if (error.isForMainFrame == false) return;
    final type = error.errorType;
    logFailure(
      "webview",
      "load failed: ${type?.name ?? "unknown"} (${error.errorCode})",
      error.description,
    );
    // The system killed WebKit's renderer, not the page's fault: load it again.
    if (type == WebResourceErrorType.webContentProcessTerminated) {
      unawaited(_controller.reload());
      return;
    }
    if (mounted) setState(() => _failure = error);
  }

  void _retry() {
    final url = _failure?.url;
    setState(() => _failure = null);
    unawaited(
      _controller.loadRequest(url == null ? widget.url : Uri.parse(url)),
    );
  }

  Future<void> _said(String? url) async {
    final at = url == null ? null : Uri.tryParse(url);
    if (at == null) return;
    final title = await _controller.getTitle();
    if (mounted) widget.onNavigated?.call(at, title);
  }

  @override
  Widget build(BuildContext context) {
    final platform = _controller.platform;
    return PopScope(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && _canGoBack) await _controller.goBack();
      },
      // The plugin's Android default draws into a texture Flutter
      // composites, which lags scrolling by a frame; hybrid composition
      // puts the native view on screen to scroll by itself.
      child: Stack(
        fit: StackFit.expand,
        children: [
          WebViewWidget.fromPlatformCreationParams(
            params: platform is AndroidWebViewController
                ? AndroidWebViewWidgetCreationParams(
                    controller: platform,
                    displayWithHybridComposition: true,
                  )
                : PlatformWebViewWidgetCreationParams(controller: platform),
          ),
          if (_failure case final failure?)
            _LoadFailed(description: failure.description, onRetry: _retry),
        ],
      ),
    );
  }
}

class _LoadFailed extends StatelessWidget {
  const _LoadFailed({required this.description, required this.onRetry});

  final String description;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surface,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(description, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onRetry,
              child: Text(context.tr.common.retry),
            ),
          ],
        ),
      ),
    ),
  );
}
