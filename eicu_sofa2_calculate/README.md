# eICU SOFA-2 rebuild calculation

This package rebuilds eICU SOFA-2 directly from source eICU PostgreSQL tables.

Status: shadow rebuild in progress after 2026-06-20 governance update. Do not promote the 20260617 development artifact for downstream analysis.

Current validation status is recorded in `sofa2_artifact_manifest.validation_status`, but the 20260617 dev artifact is superseded for first-day use because it used an `hr=max_hour/latest` snapshot endpoint.

## Decision Sources

The SQL must follow:

- `docs/eicu_sofa2_rebuild_review/00_mimic_contract_matrix.md`
- `docs/eicu_sofa2_rebuild_review/01_resp_decision_log.md` through `12_kidney_decision_log.md`
- `docs/eicu_sofa2_rebuild_review/13_provenance_field_checklist.md`
- `docs/qoderclicn_review_eicu_sofa2_decision_packet_triage_20260617.md`
- `docs/plans/2026-06-17-eicu-sofa2-sql-rebuild.md`

## Current Implemented Stage

- `sql/00_config.sql`: psql configuration and target schema creation.
- `sql/01_build_hourly_grid.sql`: all-eICU hourly grid from `eicuii.patient`.
- `sql/02_stage_resp_support.sql`: advanced ventilatory support subtype flags.
- `sql/03_stage_resp_oxygenation.sql`: PF/SF oxygenation artifact with `mimic_like_1h_pf_sf`.
- `sql/04_stage_cv.sql`: cardiovascular mechanical support, vasoactive infusion intervals, and MAP fallback.
- `sql/05_stage_platelet_liver.sql`: SOFA-2 platelet/liver per-hour raw evidence and raw scores.
- `sql/06_stage_brain.sql`: brain/CNS GCS hierarchy, sedative-aware LOCF, and delirium medication lift.
- `sql/07_stage_kidney.sql`: kidney creatinine, RRT, virtual RRT, and eICU urine-output-rate semantics aligned to MIMIC-IV `urine_output_rate`; observed-duration provenance is retained as sensitivity/provenance.
- `sql/08_build_hourly_scores.sql`: respiratory, cardiovascular, brain/CNS, kidney, and platelet/liver rolling 24h component scores.
- `sql/09_build_first_day.sql`: final policy-named hourly and first-day SOFA-2 outputs; first-day total is `SUM(max first-day organ scores)`, not `hr=23/latest` snapshot.
- `sql/10_install_current_views_manifest_assertion.sql`: manifest, current views, and artifact assertion function.
- `sql/11_qc_component_checks.sql`: initial grid, respiratory, cardiovascular, brain/CNS, kidney, and platelet/liver QC.
- `sql/12_qc_time_window_checks.sql`: final time-window, range, and naming policy QC.
- `sql/13_qc_distribution_checks.sql`: distribution summaries.
- `sql/14_build_eicu_kidney_sensitivity.sql`: kidney-only urine algorithm sensitivity artifacts.
- `sql/15_qc_eicu_kidney_sensitivity.sql`: kidney sensitivity QC and distribution summaries.

SOFA-2 respiratory, cardiovascular, brain/CNS, kidney, hemostasis/platelet, liver/bilirubin, final hourly output, first-day output, manifest, and eICU kidney-only sensitivity artifacts are implemented in package SQL. The next execution must target a validation/shadow schema and pass organ-max first-day and urine-rate QC before any external review or production promotion.

## Run Current Skeleton

```bash
psql -h "172.19.160.1" -U "postgres" -d "eicu" -X \
  -v source_schema=eicuii \
  -v target_schema=eicu_sofa2_shadow_20260620_uorate_firstday \
  -v max_hour=23 \
  -v artifact_version=20260617_sofa2_rebuild_v1 \
  -f "eicu_sofa2_calculate/sql/run_all.sql"
```

## Intended Outputs

Final outputs will be created only after all stages are implemented:

- `sofa2_hourly`
- `sofa2_first_day`
- `sofa2_hourly_current`
- `sofa2_first_day_current`
- `sofa2_artifact_manifest`
- `assert_latest_eicu_sofa2()`
- `sofa2_kidney_sensitivity_hourly`
- `sofa2_kidney_sensitivity_first_day`

The final package must not expose an ambiguous naked primary `sofa2_total`; total columns must be policy-named.

## 2026-06-20 Governance Update

The previous dev package cannot be promoted as current because `sofa2_first_day` used a snapshot endpoint:

```text
prefer hr=max_hour; otherwise latest available hour
```

The accepted endpoint is:

```text
first_day_total = SUM(max first-day organ scores)
```

The kidney urine default is aligned to MIMIC-IV `urine_output_rate` semantics using eICU `intakeoutput` as the source. Missing urine-rate evidence must not be treated as 0 urine output. Fixed-clock and observed-duration variants are retained as sensitivity/provenance axes, not as ambiguous current defaults.
