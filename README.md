# eICU SOFA-1 tri-version calculation

This package recomputes eICU SOFA-1 directly from source eICU PostgreSQL tables.
It is designed to reproduce the benchmark artifact version `20260615_sofa1_triversion_v1`.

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
  -v artifact_version=20260615_sofa1_triversion_v1 \
  -f sql/run_all.sql
```

Then check the assertion:

```sql
SELECT eicu_sofa.assert_latest_eicu_sofa1();
```

## Local release validation used by the benchmark project

The benchmark project validates this SQL package against its current PostgreSQL artifact views. The default validator checks the SOFA score contract: keys, row counts, rolling components, totals, and policy columns. Use `--strict-all-columns` to additionally audit raw/provenance columns.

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

Expected benchmark artifact row counts:

- `sofa1_first_day`: 200,859 rows
- `sofa1_hourly`: 4,117,353 rows

## Notes

- Urine output is built from urine-specific `intakeoutput.cellValueNumeric`, not cumulative `outputTotal`.
- Respiratory score uses PaO2/FiO2 only; no SpO2/FiO2 fallback is used in the main score.
- PaO2/FiO2 source order is same-offset ABG lab PF first, then PaO2 plus respiratorycharting FiO2 within +/-120 minutes.
- First-day output prefers the `hr = 23` snapshot; if an ICU stay is shorter than 24h, it uses the latest available hour.
- Same-offset vaso infusion events are ordered by source heap order (`ctid`) to reproduce the benchmark artifact generated from PostgreSQL. `ctid` ordering is deterministic only on the original loaded heap; `VACUUM FULL`, `pg_dump`/`pg_restore`, or `CREATE TABLE AS` may change a very small number of raw vaso provenance rows. The validated release contract is the SOFA rolling components and tri-version totals, which matched the benchmark artifact exactly.
- CNS day-level fallback from `apachepredvar` is applied only at first-day snapshot derivation, matching the benchmark artifact.

## License

MIT License. See `LICENSE`.
