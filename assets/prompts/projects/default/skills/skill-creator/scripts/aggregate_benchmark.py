#!/usr/bin/env python3
"""
Aggregate individual run results into benchmark summary statistics.

Reads grading.json files from run directories and produces:
- run_summary with mean, stddev, min, max for each metric
- delta between with_skill and without_skill configurations
  (with_skill minus without_skill; positive means the skill scored higher)

Usage:
    python3 aggregate_benchmark.py <benchmark_dir>

Example:
    python3 aggregate_benchmark.py benchmarks/2026-01-15T10-30-00/

An eval directory is any directory holding a configuration directory with a
grading.json (either <config>/grading.json or <config>/run-N/grading.json), so
it may be called eval-N or the eval's descriptive name.

The script supports two directory layouts:

    Workspace layout (from skill-creator iterations):
    <benchmark_dir>/
    └── <eval>/
        ├── with_skill/
        │   ├── grading.json
        │   └── run-1/grading.json
        └── without_skill/
            ├── grading.json
            └── run-1/grading.json

    Legacy layout (with runs/ subdirectory):
    <benchmark_dir>/
    └── runs/
        └── <eval>/
            ├── with_skill/
            │   └── run-1/grading.json
            └── without_skill/
                └── run-1/grading.json
"""

import argparse
import json
import math
import sys
from datetime import datetime, timezone
from pathlib import Path


def calculate_stats(values: list[float]) -> dict:
    """Calculate mean, stddev, min, max for a list of values."""
    if not values:
        return {"mean": 0.0, "stddev": 0.0, "min": 0.0, "max": 0.0}

    n = len(values)
    mean = sum(values) / n

    if n > 1:
        variance = sum((x - mean) ** 2 for x in values) / (n - 1)
        stddev = math.sqrt(variance)
    else:
        stddev = 0.0

    return {
        "mean": round(mean, 4),
        "stddev": round(stddev, 4),
        "min": round(min(values), 4),
        "max": round(max(values), 4)
    }


def _grading_files(config_dir: Path) -> list[Path]:
    """A configuration's grading.json files: one per run-N, or a lone one."""
    files = sorted(config_dir.glob("run-*/grading.json"))
    if not files and (config_dir / "grading.json").is_file():
        files = [config_dir / "grading.json"]
    return files


def _eval_dirs(search_dir: Path) -> list[Path]:
    """Directories under [search_dir] that hold at least one graded config."""
    return [
        d
        for d in sorted(search_dir.iterdir())
        if d.is_dir()
        and any(
            _grading_files(child) for child in d.iterdir() if child.is_dir()
        )
    ]


def load_run_results(benchmark_dir: Path) -> dict:
    """
    Load all run results from a benchmark directory.

    Returns dict keyed by config name (e.g. "with_skill"/"without_skill",
    or "new_skill"/"old_skill"), each containing a list of run results.
    """
    # Support both layouts: eval dirs directly under benchmark_dir, or under runs/
    runs_dir = benchmark_dir / "runs"
    if runs_dir.is_dir() and _eval_dirs(runs_dir):
        search_dir = runs_dir
    else:
        search_dir = benchmark_dir

    eval_dirs = _eval_dirs(search_dir)
    if not eval_dirs:
        print(f"No eval directories found in {benchmark_dir} or {runs_dir}")
        return {}

    results: dict[str, list] = {}

    for eval_idx, eval_dir in enumerate(eval_dirs):
        metadata_path = eval_dir / "eval_metadata.json"
        eval_id = eval_idx
        eval_name = None
        if metadata_path.exists():
            try:
                with open(metadata_path, encoding="utf-8") as mf:
                    metadata = json.load(mf)
                if isinstance(metadata, dict):
                    eval_id = metadata.get("eval_id", eval_idx)
                    eval_name = metadata.get("eval_name")
            except (json.JSONDecodeError, OSError):
                pass
        else:
            try:
                eval_id = int(eval_dir.name.split("-")[1])
            except (IndexError, ValueError):
                pass

        # Discover config directories dynamically rather than hardcoding names.
        # A config holds its runs as run-N/grading.json, or one grading.json in
        # the config directory itself when only one run was made.
        for config_dir in sorted(eval_dir.iterdir()):
            if not config_dir.is_dir():
                continue
            grading_files = _grading_files(config_dir)
            if not grading_files:
                continue
            config = config_dir.name
            if config not in results:
                results[config] = []

            for grading_file in grading_files:
                run_dir = grading_file.parent
                try:
                    run_number = int(run_dir.name.split("-")[1])
                except (IndexError, ValueError):
                    run_number = 1
                try:
                    with open(grading_file, encoding="utf-8") as f:
                        grading = json.load(f)
                except (json.JSONDecodeError, OSError) as e:
                    print(f"Warning: Invalid JSON in {grading_file}: {e}")
                    continue
                if not isinstance(grading, dict):
                    print(f"Warning: {grading_file} is not a JSON object")
                    continue

                # Extract metrics
                summary = grading.get("summary")
                summary = summary if isinstance(summary, dict) else {}
                result = {
                    "eval_id": eval_id,
                    "eval_name": eval_name,
                    "run_number": run_number,
                    "pass_rate": summary.get("pass_rate", 0.0),
                    "passed": summary.get("passed", 0),
                    "failed": summary.get("failed", 0),
                    "total": summary.get("total", 0),
                    "tokens": 0,
                }

                # Timing — grading.json first, then a sibling timing.json, which
                # can also hold the token count on its own.
                timing = grading.get("timing")
                timing = timing if isinstance(timing, dict) else {}
                result["time_seconds"] = timing.get("total_duration_seconds", 0.0)
                timing_file = run_dir / "timing.json"
                if timing_file.exists():
                    try:
                        with open(timing_file, encoding="utf-8") as tf:
                            timing_data = json.load(tf)
                        if isinstance(timing_data, dict):
                            if not result["time_seconds"]:
                                result["time_seconds"] = timing_data.get("total_duration_seconds", 0.0)
                            result["tokens"] = timing_data.get("total_tokens", 0)
                    except (json.JSONDecodeError, OSError):
                        pass

                # Extract metrics if available
                metrics = grading.get("execution_metrics")
                metrics = metrics if isinstance(metrics, dict) else {}
                result["tool_calls"] = metrics.get("total_tool_calls", 0)
                if not result.get("tokens"):
                    result["tokens"] = metrics.get("output_chars", 0)
                result["errors"] = metrics.get("errors_encountered", 0)

                # Extract expectations — viewer requires fields: text, passed, evidence
                raw_expectations = grading.get("expectations", [])
                if not isinstance(raw_expectations, list):
                    raw_expectations = []
                for exp in raw_expectations:
                    if not isinstance(exp, dict) or "text" not in exp or "passed" not in exp:
                        print(f"Warning: expectation in {grading_file} missing required fields (text, passed, evidence): {exp}")
                result["expectations"] = raw_expectations

                # Extract notes from user_notes_summary
                notes_summary = grading.get("user_notes_summary")
                notes_summary = notes_summary if isinstance(notes_summary, dict) else {}
                notes = []
                notes.extend(notes_summary.get("uncertainties", []))
                notes.extend(notes_summary.get("needs_review", []))
                notes.extend(notes_summary.get("workarounds", []))
                result["notes"] = notes

                results[config].append(result)

    return results


PRIMARY_CONFIGS = ("with_skill", "new_skill")
BASELINE_CONFIGS = ("without_skill", "old_skill")


def ordered_configs(configs: list[str]) -> list[str]:
    """Configurations in review order: the skill under test, then its baseline."""

    def rank(config: str) -> tuple[int, int]:
        if config in PRIMARY_CONFIGS:
            return (0, PRIMARY_CONFIGS.index(config))
        if config in BASELINE_CONFIGS:
            return (1, BASELINE_CONFIGS.index(config))
        return (2, 0)

    return sorted(configs, key=rank)


def aggregate_results(results: dict) -> dict:
    """
    Aggregate run results into summary statistics.

    Returns run_summary with stats for each configuration and delta. The
    primary configuration (with_skill/new_skill) comes first, the baseline
    second, and delta is primary minus baseline.
    """
    run_summary = {}
    configs = ordered_configs(list(results.keys()))

    for config in configs:
        runs = results.get(config, [])

        if not runs:
            run_summary[config] = {
                "pass_rate": {"mean": 0.0, "stddev": 0.0, "min": 0.0, "max": 0.0},
                "time_seconds": {"mean": 0.0, "stddev": 0.0, "min": 0.0, "max": 0.0},
                "tokens": {"mean": 0, "stddev": 0, "min": 0, "max": 0}
            }
            continue

        pass_rates = [r["pass_rate"] for r in runs]
        times = [r["time_seconds"] for r in runs]
        tokens = [r.get("tokens", 0) for r in runs]

        run_summary[config] = {
            "pass_rate": calculate_stats(pass_rates),
            "time_seconds": calculate_stats(times),
            "tokens": calculate_stats(tokens)
        }

    # Delta is the primary configuration (the skill) minus its baseline; with
    # no baseline there is nothing to subtract, so no delta is reported.
    primary_name = next((c for c in configs if c in PRIMARY_CONFIGS), None)
    baseline_name = next((c for c in configs if c in BASELINE_CONFIGS), None)
    if primary_name and baseline_name:
        primary = run_summary[primary_name]
        baseline = run_summary[baseline_name]
        delta_pass_rate = primary["pass_rate"]["mean"] - baseline["pass_rate"]["mean"]
        delta_time = primary["time_seconds"]["mean"] - baseline["time_seconds"]["mean"]
        delta_tokens = primary["tokens"]["mean"] - baseline["tokens"]["mean"]
        run_summary["delta"] = {
            "pass_rate": f"{delta_pass_rate:+.2f}",
            "time_seconds": f"{delta_time:+.1f}",
            "tokens": f"{delta_tokens:+.0f}"
        }

    return run_summary


def generate_benchmark(benchmark_dir: Path, skill_name: str = "", skill_path: str = "") -> dict:
    """
    Generate complete benchmark.json from run results.
    """
    results = load_run_results(benchmark_dir)
    run_summary = aggregate_results(results)

    # Build runs array for benchmark.json
    runs = []
    for config in results:
        for result in results[config]:
            runs.append({
                "eval_id": result["eval_id"],
                "eval_name": result.get("eval_name"),
                "configuration": config,
                "run_number": result["run_number"],
                "result": {
                    "pass_rate": result["pass_rate"],
                    "passed": result["passed"],
                    "failed": result["failed"],
                    "total": result["total"],
                    "time_seconds": result["time_seconds"],
                    "tokens": result.get("tokens", 0),
                    "tool_calls": result.get("tool_calls", 0),
                    "errors": result.get("errors", 0)
                },
                "expectations": result["expectations"],
                "notes": result["notes"]
            })

    # Determine eval IDs from results
    eval_ids = sorted(set(
        r["eval_id"]
        for config in results.values()
        for r in config
    ))

    benchmark = {
        "metadata": {
            "skill_name": skill_name or "<skill-name>",
            "skill_path": skill_path or "<path/to/skill>",
            "executor_model": "<model-name>",
            "analyzer_model": "<model-name>",
            "timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "evals_run": eval_ids,
            "runs_per_configuration": max((len(v) for v in results.values()), default=0)
        },
        "runs": runs,
        "run_summary": run_summary,
        "notes": []  # To be filled by analyzer
    }

    return benchmark


def generate_markdown(benchmark: dict) -> str:
    """Generate human-readable benchmark.md from benchmark data."""
    metadata = benchmark["metadata"]
    run_summary = benchmark["run_summary"]

    configs = [k for k in run_summary if k != "delta"]
    delta = run_summary.get("delta", {})
    has_baseline = len(configs) >= 2
    shown = configs[:2]
    labels = [c.replace("_", " ").title() for c in shown]

    header = "| Metric | " + " | ".join(labels)
    divider = "|--------|" + "|".join("------------" for _ in shown)
    if has_baseline:
        header += " | Delta |"
        divider += "|-------|"
    else:
        header += " |"
        divider += "|"

    def cell(config: str, key: str, fmt: str) -> str:
        stat = (run_summary.get(config) or {}).get(key) or {}
        mean = stat.get("mean", 0)
        stddev = stat.get("stddev", 0)
        return fmt.format(mean=mean, stddev=stddev)

    def row(name: str, cells: list[str], delta_key: str, suffix: str = "") -> str:
        line = f"| {name} | " + " | ".join(cells)
        if has_baseline:
            value = delta.get(delta_key, "—")
            line += f" | {value}{suffix if value != '—' else ''}"
        return line + " |"

    lines = [
        f"# Skill Benchmark: {metadata['skill_name']}",
        "",
        f"**Model**: {metadata['executor_model']}",
        f"**Date**: {metadata['timestamp']}",
        f"**Evals**: {', '.join(map(str, metadata['evals_run']))} ({metadata['runs_per_configuration']} runs each per configuration)",
        "",
        "## Summary",
        "",
        header,
        divider,
        row("Pass Rate", [cell(c, "pass_rate", "{mean:.0%} ± {stddev:.0%}") for c in shown], "pass_rate"),
        row("Time", [cell(c, "time_seconds", "{mean:.1f}s ± {stddev:.1f}s") for c in shown], "time_seconds", "s"),
        row("Tokens", [cell(c, "tokens", "{mean:.0f} ± {stddev:.0f}") for c in shown], "tokens"),
    ]

    # Notes section
    if benchmark.get("notes"):
        lines.extend(["", "## Notes", ""])
        for note in benchmark["notes"]:
            lines.append(f"- {note}")

    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(
        description="Aggregate benchmark run results into summary statistics"
    )
    parser.add_argument(
        "benchmark_dir",
        type=Path,
        help="Path to the benchmark directory"
    )
    parser.add_argument(
        "--skill-name",
        default="",
        help="Name of the skill being benchmarked"
    )
    parser.add_argument(
        "--skill-path",
        default="",
        help="Path to the skill being benchmarked"
    )
    parser.add_argument(
        "--output", "-o",
        type=Path,
        help="Output path for benchmark.json (default: <benchmark_dir>/benchmark.json)"
    )

    args = parser.parse_args()

    if not args.benchmark_dir.exists():
        print(f"Directory not found: {args.benchmark_dir}")
        sys.exit(1)

    # Generate benchmark
    benchmark = generate_benchmark(args.benchmark_dir, args.skill_name, args.skill_path)

    # Determine output paths
    output_json = args.output or (args.benchmark_dir / "benchmark.json")
    output_md = output_json.with_suffix(".md")

    # Write benchmark.json
    with open(output_json, "w", encoding="utf-8") as f:
        json.dump(benchmark, f, indent=2)
    print(f"Generated: {output_json}")

    # Write benchmark.md
    markdown = generate_markdown(benchmark)
    with open(output_md, "w", encoding="utf-8") as f:
        f.write(markdown)
    print(f"Generated: {output_md}")

    # Print summary
    run_summary = benchmark["run_summary"]
    configs = [k for k in run_summary if k != "delta"]
    delta = run_summary.get("delta", {})

    print(f"\nSummary:")
    for config in configs:
        pr = run_summary[config]["pass_rate"]["mean"]
        label = config.replace("_", " ").title()
        print(f"  {label}: {pr*100:.1f}% pass rate")
    print(f"  Delta:         {delta.get('pass_rate', '—')}")


if __name__ == "__main__":
    main()
