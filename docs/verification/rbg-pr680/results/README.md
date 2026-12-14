# results/

One `<run-id>/` directory per acceptance run: `manifest.snapshot.json`,
`run-report.json`, `acceptance-summary.md`, `executions/`.
Historical runs are never edited; staleness is decided at gate time. The gate
requires exactly one run per results directory: before re-running, archive the
previous `<run-id>/` elsewhere or pass a fresh `--results-dir`.
