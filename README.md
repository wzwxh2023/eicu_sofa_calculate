# eICU SOFA-1 tri-version calculation

This package recomputes eICU SOFA-1 directly from source eICU PostgreSQL tables.
The hourly artifact remains aligned with the benchmark version `20260615_sofa1_triversion_v1`.
The first-day artifact was corrected on 2026-06-20 to represent the first-day interval as
`SUM(max first-day organ scores)`, not the prior `hr=23/latest` snapshot.

## Policy contract

- Primary/default score: `sofa1_total_lab48_rescue`
- Sensitivity/definition anchor: `sofa1_total_strict24`
- Exploratory comparator: `sofa1_total_full48_exploratory`
- No naked `sofa1_total` column is created.

For platelet and bilirubin, the primary policy is:

1. Use strict first-day 24h evidence when present in the rolling 24h window.
2. Use 48h rescue only when strict 24h evidence is absent.
3. If both strict and rescue evidence are absent, score the component as 0 in the total.

The `full48_exploratory` score uses 48h evidence throughout and is not the default analysis score.

## Source tables

Default source schema is `eicuii`. Required source tables include:

- `patient`
- `lab`
- `respiratorycharting`
- `respiratorycare`
- `careplangeneral`
- `apachepredvar`
- `physicalexam`
- `vitalaperiodic`
- `vitalperiodic`
- `infusiondrug`
- `intakeoutput`

## Outputs

Default target schema is `eicu_sofa`.

Core tables:

- `eicu_sofa.urine_output_rate`
- `eicu_sofa.sofa1_hourly_inputs`
- `eicu_sofa.sofa1_hourly`
- `eicu_sofa.sofa1_first_day`

Current interfaces:

- `eicu_sofa.sofa1_hourly_current`
- `eicu_sofa.sofa1_first_day_current`
- `eicu_sofa.sofa1_artifact_manifest`
- `eicu_sofa.assert_latest_eicu_sofa1()`

## Requirements

- PostgreSQL >= 10
- `psql` >= 10
- eICU source tables loaded in PostgreSQL

Typical full-build runtime on the benchmark workstation was a few minutes; slower disks or constrained memory can take longer.

## Run

Run from either the package root or a parent directory; the SQL scripts use `\ir` relative includes. Authentication is handled by `.pgpass`, `PGPASSWORD`, or your normal PostgreSQL client configuration.

```bash
psql "host=YOUR_HOST port=5432 dbname=eicu user=YOUR_USER" \
  -v source_schema=eicuii \
  -v target_schema=eicu_sofa \
  -v max_hour=23 \
  -v artifact_version=20260620_sofa1_first_day_organmax_v1 \
  -f sql/run_all.sql
```

Then check the assertion:

```sql
SELECT eicu_sofa.assert_latest_eicu_sofa1();
```

## Historical release validation

The historical benchmark project validated the previous SQL package against its versioned PostgreSQL artifact tables, not the slim production current views. After the 2026-06-20 first-day definition fix, exact first-day value matching against `eicuii.eicu_sofa1_first_day_v20260615_triversion` is no longer expected, because that artifact used the old snapshot first-day policy.

Use the validator below only for hourly reproduction or for historical snapshot-package audits. Corrected first-day validation should instead check row/key counts, first-day component maxima, totals equal component sums, score ranges, and corrected-minus-snapshot deltas.

```bash
python scripts/validate_against_current_db.py \
  --host YOUR_HOST \
  --port 5432 \
  --dbname eicu \
  --user postgres \
  --target-schema eicu_sofa \
  --reference-schema eicuii
```

Strict provenance audit:

```bash
python scripts/validate_against_current_db.py \
  --target-schema eicu_sofa \
  --reference-schema eicuii \
  --strict-all-columns
```

Expected corrected artifact row counts:

- `sofa1_first_day`: 200,859 rows
- `sofa1_hourly`: 4,117,353 rows

## Notes

- Urine output is built from urine-specific `intakeoutput.cellValueNumeric`, not cumulative `outputTotal`.
- Respiratory score uses PaO2/FiO2 only; no SpO2/FiO2 fallback is used in the main score.
- PaO2/FiO2 source order is same-offset ABG lab PF first, then PaO2 plus respiratorycharting FiO2 within +/-120 minutes.
- First-day output is derived from the hourly table as `SUM(max first-day organ scores)`. The `hr = 23` or latest-available snapshot is retained only as explicit snapshot audit totals.
- In the benchmark production database, `eicuii.eicu_sofa1_*_current` are slim analysis-facing views. Do not treat those views as updated until the corrected first-day artifact is explicitly rebuilt and promoted.
- Same-offset vaso infusion events are ordered by source heap order (`ctid`) to reproduce hourly benchmark behavior. `ctid` ordering is deterministic only on the original loaded heap; `VACUUM FULL`, `pg_dump`/`pg_restore`, or `CREATE TABLE AS` may change a very small number of raw vaso provenance rows.
- CNS day-level fallback from `apachepredvar` is applied only when the first-day hourly CNS component is missing. It is not used to fill the hourly trajectory.

## License

MIT License. See `LICENSE`.
