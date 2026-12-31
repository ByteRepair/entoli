#!/usr/bin/env python3
"""Generate a static review page for eval results.

Reads the workspace directory, discovers runs (directories with outputs/),
and embeds all output data into a self-contained HTML page, published with
the artifact tool. The page has no server; feedback is kept in the page's
local storage and offered as text to copy back into the chat.

Usage:
    python3 generate_review.py <workspace-path> --static review.html
    python3 generate_review.py <workspace-path> --static review.html --previous-workspace /path/to/old

No dependencies beyond the Python stdlib are required.
"""

from __future__ import annotations

import argparse
import base64
import json
import mimetypes
import re
import sys
from pathlib import Path

# Files to exclude from output listings
METADATA_FILES = {"transcript.md", "user_notes.md", "metrics.json"}

# Extensions we render as inline text
TEXT_EXTENSIONS = {
    ".txt", ".md", ".json", ".csv", ".py", ".js", ".ts", ".tsx", ".jsx",
    ".yaml", ".yml", ".xml", ".html", ".css", ".sh", ".rb", ".go", ".rs",
    ".java", ".c", ".cpp", ".h", ".hpp", ".sql", ".r", ".toml",
}

# Extensions we render as inline images
IMAGE_EXTENSIONS = {".png", ".jpg", ".jpeg", ".gif", ".svg", ".webp"}

# MIME type overrides for common types
MIME_OVERRIDES = {
    ".svg": "image/svg+xml",
    ".xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    ".docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    ".pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
}


def get_mime_type(path: Path) -> str:
    ext = path.suffix.lower()
    if ext in MIME_OVERRIDES:
        return MIME_OVERRIDES[ext]
    mime, _ = mimetypes.guess_type(str(path))
    return mime or "application/octet-stream"


# The candidate configurations, in the order they should be reviewed: the
# skill under test first, then its baseline.
PRIMARY_CONFIGS = ("with_skill", "new_skill")
BASELINE_CONFIGS = ("without_skill", "old_skill")


def config_rank(config: str) -> int:
    if config in PRIMARY_CONFIGS:
        return 0
    if config in BASELINE_CONFIGS:
        return 1
    return 2


def _eval_id_key(eval_id: object) -> tuple[int, object]:
    """Sortable key for an eval_id that may be a number, a string, or None."""
    if eval_id is None:
        return (2, 0)
    try:
        return (0, int(eval_id))
    except (TypeError, ValueError):
        return (1, str(eval_id))


def find_runs(workspace: Path) -> list[dict]:
    """Recursively find directories that contain an outputs/ subdirectory."""
    runs: list[dict] = []
    _find_runs_recursive(workspace, workspace, runs)
    runs.sort(
        key=lambda r: (
            _eval_id_key(r.get("eval_id")),
            config_rank(r.get("config", "")),
            r["id"],
        )
    )
    return runs


def _find_runs_recursive(root: Path, current: Path, runs: list[dict]) -> None:
    if not current.is_dir():
        return

    outputs_dir = current / "outputs"
    if outputs_dir.is_dir():
        run = build_run(root, current)
        if run:
            runs.append(run)
        return

    skip = {"node_modules", ".git", "__pycache__", "skill", "inputs"}
    for child in sorted(current.iterdir()):
        if child.is_dir() and child.name not in skip:
            _find_runs_recursive(root, child, runs)


# A file shared by every run under an eval (eval_metadata.json, an eval-level
# grading.json) is parsed once per process, not once per run.
_JSON_CACHE: dict[Path, dict | None] = {}


def _read_json_object(path: Path) -> dict | None:
    if path not in _JSON_CACHE:
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            _JSON_CACHE[path] = data if isinstance(data, dict) else None
        except (json.JSONDecodeError, OSError, UnicodeDecodeError):
            _JSON_CACHE[path] = None
    return _JSON_CACHE[path]


def _nearest_json(start: Path, root: Path, name: str) -> dict | None:
    """The nearest parseable JSON file called [name], from [start] up to [root].

    A corrupt file is skipped rather than ending the walk, so a half-written
    copy one level down does not hide the valid one above it.
    """
    current = start
    while True:
        candidate = current / name
        if candidate.is_file():
            data = _read_json_object(candidate)
            if data is not None:
                return data
        if current == root or current.parent == current:
            return None
        current = current.parent


def config_of(run_dir: Path, root: Path) -> str:
    """The configuration a run belongs to: the directory named for it.

    A run is the directory holding outputs/, which is the configuration
    directory (<eval>/<config>/outputs) or a run-N under it
    (<eval>/<config>/run-N/outputs).
    """
    current = run_dir
    while current != root and current.parent != current:
        if current.name in PRIMARY_CONFIGS or current.name in BASELINE_CONFIGS:
            return current.name
        current = current.parent
    if re.fullmatch(r"run-\d+", run_dir.name) and run_dir.parent != root:
        return run_dir.parent.name
    return run_dir.name


def build_run(root: Path, run_dir: Path) -> dict | None:
    """Build a run dict with prompt, outputs, and grading data."""
    prompt = ""
    eval_id = None

    # Try eval_metadata.json — in the run directory or any ancestor up to the
    # workspace, so iteration-N/<eval>/<config>/run-1 finds <eval>'s copy.
    metadata = _nearest_json(run_dir, root, "eval_metadata.json")
    if metadata is not None:
        prompt = metadata.get("prompt", "")
        eval_id = metadata.get("eval_id")

    # Fall back to transcript.md
    if not prompt:
        for candidate in [run_dir / "transcript.md", run_dir / "outputs" / "transcript.md"]:
            if candidate.exists():
                try:
                    text = candidate.read_text(encoding="utf-8", errors="replace")
                    match = re.search(r"## Eval Prompt\n\n([\s\S]*?)(?=\n##|$)", text)
                    if match:
                        prompt = match.group(1).strip()
                except OSError:
                    pass
                if prompt:
                    break

    if not prompt:
        prompt = "(No prompt found)"

    run_id = str(run_dir.relative_to(root)).replace("/", "-").replace("\\", "-")

    # Collect output files
    outputs_dir = run_dir / "outputs"
    output_files: list[dict] = []
    if outputs_dir.is_dir():
        for f in sorted(outputs_dir.iterdir()):
            if f.is_file() and f.name not in METADATA_FILES:
                output_files.append(embed_file(f))

    # Load grading if present
    grading = _nearest_json(run_dir, root, "grading.json")

    return {
        "id": run_id,
        "prompt": prompt,
        "eval_id": eval_id,
        "config": config_of(run_dir, root),
        "outputs": output_files,
        "grading": grading,
    }


def embed_file(path: Path) -> dict:
    """Read a file and return an embedded representation."""
    ext = path.suffix.lower()
    mime = get_mime_type(path)

    if ext in TEXT_EXTENSIONS:
        try:
            content = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            content = "(Error reading file)"
        return {
            "name": path.name,
            "type": "text",
            "content": content,
        }
    elif ext in IMAGE_EXTENSIONS:
        try:
            raw = path.read_bytes()
            b64 = base64.b64encode(raw).decode("ascii")
        except OSError:
            return {"name": path.name, "type": "error", "content": "(Error reading file)"}
        return {
            "name": path.name,
            "type": "image",
            "mime": mime,
            "data_uri": f"data:{mime};base64,{b64}",
        }
    elif ext == ".pdf":
        try:
            raw = path.read_bytes()
            b64 = base64.b64encode(raw).decode("ascii")
        except OSError:
            return {"name": path.name, "type": "error", "content": "(Error reading file)"}
        return {
            "name": path.name,
            "type": "pdf",
            "data_uri": f"data:{mime};base64,{b64}",
        }
    else:
        # Binary / unknown — base64 download link
        try:
            raw = path.read_bytes()
            b64 = base64.b64encode(raw).decode("ascii")
        except OSError:
            return {"name": path.name, "type": "error", "content": "(Error reading file)"}
        return {
            "name": path.name,
            "type": "binary",
            "mime": mime,
            "data_uri": f"data:{mime};base64,{b64}",
        }


def load_previous_iteration(workspace: Path) -> dict[str, dict]:
    """Load previous iteration's feedback and outputs.

    Returns a map of run_id -> {"feedback": str, "outputs": list[dict]}.
    """
    result: dict[str, dict] = {}

    # Load feedback
    feedback_map: dict[str, str] = {}
    feedback_path = workspace / "feedback.json"
    if feedback_path.exists():
        try:
            data = json.loads(feedback_path.read_text(encoding="utf-8"))
            feedback_map = {
                r["run_id"]: r["feedback"]
                for r in data.get("reviews", [])
                if r.get("feedback", "").strip()
            }
        except (json.JSONDecodeError, OSError, KeyError):
            pass

    # Load runs (to get outputs)
    prev_runs = find_runs(workspace)
    for run in prev_runs:
        result[run["id"]] = {
            "feedback": feedback_map.get(run["id"], ""),
            "outputs": run.get("outputs", []),
        }

    # Also add feedback for run_ids that had feedback but no matching run
    for run_id, fb in feedback_map.items():
        if run_id not in result:
            result[run_id] = {"feedback": fb, "outputs": []}

    return result


def generate_html(
    runs: list[dict],
    skill_name: str,
    previous: dict[str, dict] | None = None,
    benchmark: dict | None = None,
    iteration_name: str = "",
) -> str:
    """Generate the complete standalone HTML page with embedded data."""
    template_path = Path(__file__).parent / "viewer.html"
    template = template_path.read_text(encoding="utf-8")

    # Build previous_feedback and previous_outputs maps for the template
    previous_feedback: dict[str, str] = {}
    previous_outputs: dict[str, list[dict]] = {}
    if previous:
        for run_id, data in previous.items():
            if data.get("feedback"):
                previous_feedback[run_id] = data["feedback"]
            if data.get("outputs"):
                previous_outputs[run_id] = data["outputs"]

    embedded = {
        "skill_name": skill_name,
        "iteration": iteration_name,
        "runs": runs,
        "previous_feedback": previous_feedback,
        "previous_outputs": previous_outputs,
    }
    if benchmark:
        embedded["benchmark"] = benchmark

    # A `<` in the data (an output file holding HTML) must not end the <script>
    # element that carries it.
    data_json = json.dumps(embedded).replace("<", "\\u003c")

    return template.replace("/*__EMBEDDED_DATA__*/", f"const EMBEDDED_DATA = {data_json};")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate a static eval review page")
    parser.add_argument("workspace", type=Path, help="Path to workspace directory")
    parser.add_argument(
        "--static", "-s", type=Path, required=True,
        help="Path to write the HTML review page to",
    )
    parser.add_argument("--skill-name", "-n", type=str, default=None, help="Skill name for header")
    parser.add_argument(
        "--previous-workspace", type=Path, default=None,
        help="Path to previous iteration's workspace (shows old outputs and feedback as context)",
    )
    parser.add_argument(
        "--benchmark", type=Path, default=None,
        help="Path to benchmark.json to show in the Benchmark tab",
    )
    args = parser.parse_args()

    workspace = args.workspace.resolve()
    if not workspace.is_dir():
        print(f"Error: {workspace} is not a directory", file=sys.stderr)
        sys.exit(1)

    runs = find_runs(workspace)
    if not runs:
        print(f"No runs found in {workspace}", file=sys.stderr)
        sys.exit(1)

    skill_name = args.skill_name or workspace.name.replace("-workspace", "")

    previous: dict[str, dict] = {}
    if args.previous_workspace:
        previous = load_previous_iteration(args.previous_workspace.resolve())

    benchmark = None
    if args.benchmark and args.benchmark.exists():
        try:
            benchmark = json.loads(args.benchmark.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError):
            pass

    html = generate_html(runs, skill_name, previous, benchmark, workspace.name)
    args.static.parent.mkdir(parents=True, exist_ok=True)
    args.static.write_text(html, encoding="utf-8")
    print(f"\n  Static viewer written to: {args.static}\n")


if __name__ == "__main__":
    main()
