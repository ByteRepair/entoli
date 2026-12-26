import "package:entoli_core/model/artifact_style.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  group("injectBaseStyles", () {
    test("inserts fonts and style into an existing <head>", () {
      final html =
          "<!DOCTYPE html><html><head><title>x</title></head><body><p>hi</p></body></html>";
      final out = injectBaseStyles(html);

      expect(out, contains("<!-- entoli-base-css -->"));
      expect(out, contains("fonts.googleapis.com"));
      expect(out, contains("--accent: #8b1a1a;"));
      expect(out, contains("<title>x</title>"));
      expect(out, contains("<p>hi</p>"));
    });

    test("opens a <head> when the html has one but no head", () {
      final html = "<!DOCTYPE html><html><body><h1>hi</h1></body></html>";
      final out = injectBaseStyles(html);

      expect(out, contains("<head>"));
      expect(out, contains("<!-- entoli-base-css -->"));
      expect(out, contains("<h1>hi</h1>"));
      expect(out.indexOf("<head>"), lessThan(out.indexOf("<body>")));
    });

    test("wraps a bare fragment in a full document", () {
      final html = "<h1>Just a heading</h1>";
      final out = injectBaseStyles(html);

      expect(out, startsWith("<!DOCTYPE html>"));
      expect(out, contains("<head>"));
      expect(out, contains("<!-- entoli-base-css -->"));
      expect(out, contains("<h1>Just a heading</h1>"));
    });

    test("does not inject twice when the marker is already present", () {
      const html =
          "<!DOCTYPE html><html><head><!-- entoli-base-css --><style>x{}</style></head><body></body></html>";
      final out = injectBaseStyles(html);

      expect("<!-- entoli-base-css -->".allMatches(out).length, 1);
      expect(out, contains("x{}"));
      expect(out, isNot(contains("fonts.googleapis.com")));
    });

    test("preserves the model's own <style> block after the base style", () {
      const withModel =
          '<!DOCTYPE html><html><head><style>h1 { color: rebeccapurple; }</style></head><body><h1>x</h1></body></html>';
      final out = injectBaseStyles(withModel);

      expect(out, contains("<!-- entoli-base-css -->"));
      expect(out, contains("rebeccapurple"));
      // The base injection lands before the model's style, so the model wins
      // on equal specificity.
      expect(
        out.indexOf("<!-- entoli-base-css -->"),
        lessThan(out.indexOf("rebeccapurple")),
      );
    });
  });

  group("injectLiveReload", () {
    test("inserts a polling script with the version and URL", () {
      const html = "<html><body><p>hi</p></body></html>";
      final out = injectLiveReload(
        html,
        versionUrl: "/default/c1/a1/index.html?__entoli_version=1",
        version: 3,
      );

      expect(out, contains("<!-- entoli-live-reload -->"));
      expect(out, contains("const version = 3;"));
      expect(out, contains("__entoli_version=1"));
      expect(out, contains("location.reload()"));
      expect(
        out.indexOf("entoli-live-reload"),
        lessThan(out.indexOf("</body>")),
      );
    });

    test("does not inject twice", () {
      const html =
          "<html><body><!-- entoli-live-reload --><script></script></body></html>";
      final out = injectLiveReload(html, versionUrl: "/x", version: 1);
      expect("<!-- entoli-live-reload -->".allMatches(out).length, 1);
    });
  });
}
