import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:entoli_core/model/media_tools.dart";
import "package:entoli_media/entoli_media.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

/// The repository root, found by the shim's build script.
String? _repoRoot() {
  var dir = Directory.current.absolute.path;
  for (var i = 0; i < 6; i++) {
    if (File(p.join(dir, "tool", "media", "build.sh")).existsSync()) {
      return dir;
    }
    dir = p.dirname(dir);
  }
  return null;
}

/// The shim `tool/media/build.sh` staged for this host, or null.
String? _hostShim(String root) {
  final target = switch (Platform.operatingSystem) {
    "macos" => ("macos-arm64", p.join("EntoliMedia.framework", "EntoliMedia")),
    "linux" => ("linux-x64", "libentoli_media.so"),
    "windows" => ("win-x64", "entoli_media.dll"),
    _ => null,
  };
  if (target == null) return null;
  final path = p.join(root, "build", "media", target.$1, target.$2);
  return File(path).existsSync() ? path : null;
}

/// A one-page PDF with the text "Hello Media".
void _writePdf(String path) {
  const text = "BT /F1 24 Tf 30 100 Td (Hello Media) Tj ET\n";
  final objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] "
        "/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    "<< /Length ${text.length} >>\nstream\n${text}endstream",
  ];
  final out = StringBuffer("%PDF-1.4\n");
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write("${i + 1} 0 obj\n${objects[i]}\nendobj\n");
  }
  final xref = out.length;
  out.write("xref\n0 ${objects.length + 1}\n0000000000 65535 f \n");
  for (final offset in offsets) {
    out.write("${offset.toString().padLeft(10, "0")} 00000 n \n");
  }
  out.write(
    "trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n"
    "startxref\n$xref\n%%EOF\n",
  );
  File(path).writeAsStringSync(out.toString());
}

/// A one-second 8000 Hz mono 16-bit PCM WAV.
void _writeWav(String path) {
  const rate = 8000, samples = rate, data = samples * 2;
  final out = BytesBuilder();
  void u16(int v) => out.add([v & 0xff, (v >> 8) & 0xff]);
  void u32(int v) =>
      out.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
  out.add("RIFF".codeUnits);
  u32(36 + data);
  out.add("WAVEfmt ".codeUnits);
  u32(16);
  u16(1);
  u16(1);
  u32(rate);
  u32(rate * 2);
  u16(2);
  u16(16);
  out.add("data".codeUnits);
  u32(data);
  for (var i = 0; i < samples; i++) {
    u16(i % 20 < 10 ? 8000 : -8000);
  }
  File(path).writeAsBytesSync(out.takeBytes());
}

/// A 1x1 transparent PNG.
final _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=",
);

void main() {
  final root = _repoRoot();
  final shim = root == null ? null : _hostShim(root);

  test(
    "the host's built shim answers each library",
    () async {
      final tools = (await NativeTools.open(path: shim!))!;
      addTearDown(tools.close);
      final dir = Directory.systemTemp.createTempSync("entoli-media-test");
      addTearDown(() => dir.deleteSync(recursive: true));
      _writePdf(p.join(dir.path, "one.pdf"));
      _writeWav(p.join(dir.path, "tone.wav"));
      File(p.join(dir.path, "dot.png")).writeAsBytesSync(_png);
      Future<Map<String, Object?>> result(
        String op,
        Map<String, Object?> args,
      ) async {
        final outcome = await tools.call(op, args).outcome;
        expect(outcome.ok, isTrue, reason: "$op: ${outcome.error}");
        expect(outcome.result, isA<Map>(), reason: op);
        return (outcome.result as Map).cast<String, Object?>();
      }

      final info = await result(PdfOp.info.op, {
        "path": p.join(dir.path, "one.pdf"),
      });
      expect(info["pages"], 1);
      final text = await result(PdfOp.extractText.op, {
        "path": p.join(dir.path, "one.pdf"),
      });
      expect(text["text"], contains("Hello Media"));
      final probe = await result(MediaOp.probe.op, {
        "path": p.join(dir.path, "tone.wav"),
      });
      expect(probe["duration"], isNotNull);
      final identify = await result(ImageOp.identify.op, {
        "path": p.join(dir.path, "dot.png"),
      });
      expect(identify["width"], 1);
    },
    skip: shim == null ? "no build/media shim; run tool/media/build.sh" : null,
  );

  test(
    "a rewrite stages its output and lands at its destination",
    () async {
      final tools = (await NativeTools.open(path: shim!))!;
      addTearDown(tools.close);
      final dir = Directory.systemTemp.createTempSync("entoli-media-test");
      addTearDown(() => dir.deleteSync(recursive: true));
      final input = p.join(dir.path, "dot.png");
      File(input).writeAsBytesSync(_png);
      final staging = p.join(dir.path, ".entoli-tmp");
      final output = p.join(dir.path, "big.png");
      final outcome = await tools.call(ImageOp.resize.op, {
        "path": input,
        "output": output,
        "width": 2,
        "height": 2,
      }, stagingRoot: staging).outcome;
      expect(outcome.ok, isTrue, reason: outcome.error);
      expect((outcome.result as Map)["output"], output);
      expect(File(output).existsSync(), isTrue);
      final left = Directory(staging).existsSync()
          ? Directory(staging).listSync()
          : const <FileSystemEntity>[];
      expect(left, isEmpty);

      // A failed write leaves an existing destination untouched and cleans up.
      final before = File(output).readAsBytesSync();
      final failed = await tools.call(ImageOp.convert.op, {
        "path": p.join(dir.path, "missing.png"),
        "output": output,
      }, stagingRoot: staging).outcome;
      expect(failed.ok, isFalse);
      expect(File(output).readAsBytesSync(), before);
      final leftAfter = Directory(staging).existsSync()
          ? Directory(staging).listSync()
          : const <FileSystemEntity>[];
      expect(leftAfter, isEmpty);
    },
    skip: shim == null ? "no build/media shim; run tool/media/build.sh" : null,
  );

  test(
    "a build with no shim offers no tools",
    () async {
      expect(await NativeTools.open(), isNull);
    },
    skip: Platform.environment["ENTOLI_MEDIA_LIB"] != null
        ? "ENTOLI_MEDIA_LIB names a shim"
        : null,
  );
}
