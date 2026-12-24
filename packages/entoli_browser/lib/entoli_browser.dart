/// The browser the agent drives: `DesktopBrowser` on the desktops,
/// `WebViewBrowser` on the phones, behind the core's `AgentBrowser`, and the
/// Helium download the desktop driver launches by default. See `AGENTS.md`
/// beside this file.
library;

export "cdp_browser.dart" show DesktopBrowser, WebViewBrowser;
export "helium.dart" show HeliumDownload;
