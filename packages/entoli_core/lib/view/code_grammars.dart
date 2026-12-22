import "package:re_highlight/re_highlight.dart";
import "package:re_highlight/languages/bash.dart";
import "package:re_highlight/languages/c.dart";
import "package:re_highlight/languages/cmake.dart";
import "package:re_highlight/languages/cpp.dart";
import "package:re_highlight/languages/csharp.dart";
import "package:re_highlight/languages/css.dart";
import "package:re_highlight/languages/dart.dart";
import "package:re_highlight/languages/diff.dart";
import "package:re_highlight/languages/dockerfile.dart";
import "package:re_highlight/languages/go.dart";
import "package:re_highlight/languages/gradle.dart";
import "package:re_highlight/languages/ini.dart";
import "package:re_highlight/languages/java.dart";
import "package:re_highlight/languages/javascript.dart";
import "package:re_highlight/languages/json.dart";
import "package:re_highlight/languages/kotlin.dart";
import "package:re_highlight/languages/lua.dart";
import "package:re_highlight/languages/makefile.dart";
import "package:re_highlight/languages/markdown.dart";
import "package:re_highlight/languages/php.dart";
import "package:re_highlight/languages/plaintext.dart";
import "package:re_highlight/languages/powershell.dart";
import "package:re_highlight/languages/properties.dart";
import "package:re_highlight/languages/python.dart";
import "package:re_highlight/languages/ruby.dart";
import "package:re_highlight/languages/rust.dart";
import "package:re_highlight/languages/shell.dart";
import "package:re_highlight/languages/sql.dart";
import "package:re_highlight/languages/typescript.dart";
import "package:re_highlight/languages/xml.dart";
import "package:re_highlight/languages/yaml.dart";

/// The grammars a fence can name: all 197 `re_highlight` ships cost 359 KB
/// gzipped where these thirty-one cost 56 KB, since a grammar is data and
/// nothing tree-shakes it. Swift is the deliberate omission, its grammar
/// larger than all of these together; anything else is drawn plain. Each
/// grammar brings its own aliases.
final grammars = <String, Mode>{
  "bash": langBash,
  "c": langC,
  "cmake": langCmake,
  "cpp": langCpp,
  "csharp": langCsharp,
  "css": langCss,
  "dart": langDart,
  "diff": langDiff,
  "dockerfile": langDockerfile,
  "go": langGo,
  "gradle": langGradle,
  "ini": langIni,
  "java": langJava,
  "javascript": langJavascript,
  "json": langJson,
  "kotlin": langKotlin,
  "lua": langLua,
  "makefile": langMakefile,
  "markdown": langMarkdown,
  "php": langPhp,
  "plaintext": langPlaintext,
  "powershell": langPowershell,
  "properties": langProperties,
  "python": langPython,
  "ruby": langRuby,
  "rust": langRust,
  "shell": langShell,
  "sql": langSql,
  "typescript": langTypescript,
  "xml": langXml,
  "yaml": langYaml,
};

/// Lazy, like every top-level `final`: a conversation with no fenced block in
/// it never compiles a grammar.
final highlighter = Highlight()..registerLanguages(grammars);

/// A few names carry no extension, and a few extensions name a dialect no
/// grammar lists.
({String name, Mode mode})? grammarOfFile(String fileName) {
  final base = fileName.split("/").last.toLowerCase();
  final dot = base.lastIndexOf(".");
  final key =
      _grammarByName[base] ??
      (dot > 0
          ? _grammarByExtension[base.substring(dot + 1)] ??
                base.substring(dot + 1)
          : null);
  final mode = key == null ? null : highlighter.getLanguage(key);
  if (mode == null) return null;
  for (final MapEntry(key: name, value: grammar) in grammars.entries) {
    if (identical(grammar, mode)) return (name: name, mode: mode);
  }
  return null;
}

const _grammarByName = {
  "makefile": "makefile",
  "gnumakefile": "makefile",
  "dockerfile": "dockerfile",
  "containerfile": "dockerfile",
  "cmakelists.txt": "cmake",
  ".bashrc": "bash",
  ".zshrc": "bash",
  ".profile": "bash",
  ".env": "properties",
};

const _grammarByExtension = {
  "jsonl": "json",
  "cfg": "ini",
  "conf": "ini",
  "env": "properties",
  "htm": "xml",
};
