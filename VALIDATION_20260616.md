# eICU SOFA-1 SQL package validation - 2026-06-16

## Build target

Validation schema:

- `eicu_sofa_calc_validation_20260616`

Reference artifact tables:

- `eicuii.eicu_sofa1_hourly_v20260615_triversion`
- `eicuii.eicu_sofa1_first_day_v20260615_triversion`

Artifact version:

- `20260615_sofa1_triversion_v1`

Primary policy:

- `lab48_rescue`

## Full SQL build

Command used:

```bash
psql "host=YOUR_HOST port=5432 dbname=eicu user=postgres" \
  -v source_schema=eicuii \
  -v target_schema=eicu_sofa_calc_validation_20260616 \
  -v max_hour=23 \
  -v artifact_version=20260615_sofa1_triversion_v1 \
  -f eicu_sofa_calculate/sql/run_all.sql
```

Build status: PASS.

Core QC output:

| Metric | Value |
|---|---:|
| first_day_rows | 200,859 |
| hourly_rows | 4,117,353 |
| first_day_unique_patientunitstayid | true |
| hourly_unique_patientunitstayid_hr | true |
| lab48_rescue_gt_strict24_first_day | 7,903 |
| full48_gt_strict24_first_day | 14,061 |
| platelet_lab48_rescue_used_first_day | 22,243 |
| bilirubin_lab48_rescue_used_first_day | 40,609 |

Delta distributions match the benchmark checkpoint:

- `sofa1_total_lab48_rescue - sofa1_total_strict24`: 0=192,956; 1=5,179; 2=1,918; 3=445; 4=223; 5=87; 6=40; 7=9; 8=2.
- `sofa1_total_full48_exploratory - sofa1_total_strict24`: 0=186,798; 1=10,500; 2=2,581; 3=577; 4=260; 5=90; 6=42; 7=9; 8=2.

## Score-contract validation

Command used:

```bash
conda run -n ml python eicu_sofa_calculate/scripts/validate_against_current_db.py \
  --target-schema eicu_sofa_calc_validation_20260616
```

Status: PASS.

Evidence:

- hourly rows: 4,117,353 target vs 4,117,353 reference.
- first-day rows: 200,859 target vs 200,859 reference.
- column order/count matches the versioned artifact tables: 84 hourly columns and 91 first-day columns.
- keys match exactly.
- all score-contract columns match within tolerance.

The default score-contract validator excludes these raw/provenance columns:

- `dopamine_max`
- `epinephrine_max`
- `norepinephrine_max`
- `any_sofa_vaso`
- `cardiovascular_hourly`

These columns are excluded because the legacy benchmark artifact was generated from a vaso interval query with implicit same-offset event ordering. `cardiovascular_hourly` is the per-hour cardiovascular sub-score; same-offset vaso ordering can flip a few per-hour raw values by +/-1, but `cardiovascular_24hours` and all validated tri-version totals match exactly.

## Strict all-column audit

Command used:

```bash
conda run -n ml python eicu_sofa_calculate/scripts/validate_against_current_db.py \
  --target-schema eicu_sofa_calc_validation_20260616 \
  --strict-all-columns
```

Status: FAIL with known non-score raw/provenance differences.

Observed strict differences:

| Table | Column | Mismatched rows |
|---|---|---:|
| hourly | `norepinephrine_max` | 34 |
| hourly | `cardiovascular_hourly` | 13 |
| hourly | `epinephrine_max` | 5 |
| hourly | `any_sofa_vaso` | 1 |
| first_day | `norepinephrine_max` | 3 |
| first_day | `cardiovascular_hourly` | 2 |

No strict differences remain in tri-version totals, rolling organ components, lab policy flags, row counts, keys, or primary policy metadata.

## Release interpretation

The SQL package reproduces the benchmark SOFA-1 score contract exactly:

- `sofa1_total_lab48_rescue`
- `sofa1_total_strict24`
- `sofa1_total_full48_exploratory`
- rolling organ components used to form those totals
- lab rescue policy fields
- first-day and hourly key structure

The package does not byte-for-byte reproduce a few legacy raw vaso provenance snapshots caused by implicit same-offset infusion event ordering in the original artifact pipeline. The released SQL fixes that ordering explicitly with source heap order (`ctid`) and keeps the score contract identical.

## Legacy pipeline re-run check

To test whether strict raw/provenance equality is reproducible at all, the original benchmark input SQL `sql/eicu_sofa1_hourly_inputs.sql` was re-run against the current source database in a temporary session and compared with `eicuii.eicu_sofa1_hourly_current`.

Result:

| Field | Mismatched hourly rows |
|---|---:|
| `norepinephrine_max` | 58 |
| `epinephrine_max` | 4 |
| `dopamine_max` | 4 |
| `any_sofa_vaso` | 20 |
| `vaso_dose_unknown_any` | 8 |

This means the legacy raw vaso provenance columns are not strictly reproducible even by re-running the original input SQL, because same-offset infusion events were ordered implicitly. The release package therefore validates the reproducible scientific contract against the versioned artifact tables: rolling organ components, tri-version SOFA totals, policy fields, keys, and row counts.
