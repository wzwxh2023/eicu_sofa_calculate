\ir 00_config.sql

-- Build MIMIC-style urine-output-rate evidence from source eICU intakeoutput.
-- This mirrors the project artifact `output/v2/eicu/data/urine_output_rate.csv`.

DROP TABLE IF EXISTS :"target_schema".urine_output_rate CASCADE;
DROP TABLE IF EXISTS tmp_eicu_uorate_events;
DROP TABLE IF EXISTS tmp_eicu_uorate_tm;

CREATE TEMP TABLE tmp_eicu_uorate_events AS
SELECT
    i.patientunitstayid,
    i.intakeoutputoffset AS chartoffset,
    SUM(i.cellvaluenumeric) AS urineoutput,
    COUNT(*) AS raw_rows
FROM :"source_schema".intakeoutput i
JOIN :"source_schema".patient p USING (patientunitstayid)
WHERE i.intakeoutputoffset >= 0
  AND (p.unitdischargeoffset IS NULL OR i.intakeoutputoffset <= p.unitdischargeoffset)
  AND i.cellvaluenumeric BETWEEN 0 AND 10000
  AND i.cellpath ILIKE '%|Output (ml)|%'
  AND LOWER(i.celllabel) ~ '(urine|urinary|void|foley|catheter|urethral)'
  AND LOWER(i.celllabel) !~ '(count|occurrence|number)'
GROUP BY i.patientunitstayid, i.intakeoutputoffset;
CREATE INDEX ON tmp_eicu_uorate_events(patientunitstayid, chartoffset);

CREATE TEMP TABLE tmp_eicu_uorate_tm AS
WITH ordered AS (
    SELECT
        patientunitstayid,
        chartoffset,
        urineoutput,
        raw_rows,
        LAG(chartoffset) OVER w AS previous_chartoffset,
        MIN(chartoffset) OVER (PARTITION BY patientunitstayid) AS first_urine_offset
    FROM tmp_eicu_uorate_events
    WINDOW w AS (PARTITION BY patientunitstayid ORDER BY chartoffset)
)
SELECT
    patientunitstayid,
    chartoffset,
    urineoutput,
    raw_rows,
    previous_chartoffset,
    first_urine_offset AS uo_first_gap_min,
    (previous_chartoffset IS NULL) AS is_first_urine_event,
    CASE
        WHEN previous_chartoffset IS NULL THEN GREATEST(chartoffset, 0)
        ELSE GREATEST(chartoffset - previous_chartoffset, 0)
    END AS tm_since_last_uo_min
FROM ordered;
CREATE INDEX ON tmp_eicu_uorate_tm(patientunitstayid, chartoffset);

CREATE TABLE :"target_schema".urine_output_rate AS
WITH rolled AS (
    SELECT
        io.patientunitstayid,
        io.chartoffset,
        GREATEST(CEIL(io.chartoffset / 60.0)::int - 1, 0) AS hr,
        io.urineoutput AS uo,
        io.raw_rows AS raw_rows_at_offset,
        SUM(iosum.urineoutput) AS urineoutput_24hr,
        SUM(iosum.tm_since_last_uo_min) / 60.0 AS uo_tm_24hr,
        COUNT(*) AS uo_n_events_24hr,
        MAX(iosum.tm_since_last_uo_min) AS uo_max_gap_24hr_min,
        MIN(io.uo_first_gap_min) AS uo_first_gap_min,
        BOOL_OR(iosum.is_first_urine_event) AS uo_window_includes_first_event
    FROM tmp_eicu_uorate_tm io
    LEFT JOIN tmp_eicu_uorate_tm iosum
      ON io.patientunitstayid = iosum.patientunitstayid
     AND io.chartoffset >= iosum.chartoffset
     AND io.chartoffset <= iosum.chartoffset + 1380
    GROUP BY io.patientunitstayid, io.chartoffset, io.urineoutput, io.raw_rows
)
SELECT
    patientunitstayid,
    chartoffset,
    hr,
    uo,
    raw_rows_at_offset,
    urineoutput_24hr,
    ROUND(uo_tm_24hr::numeric, 4) AS uo_tm_24hr,
    CASE
        WHEN uo_tm_24hr BETWEEN 22 AND 30 THEN urineoutput_24hr / uo_tm_24hr * 24
        ELSE NULL
    END AS uo_24hr,
    (uo_tm_24hr BETWEEN 22 AND 30) AS uo_24hr_available,
    uo_n_events_24hr,
    uo_max_gap_24hr_min,
    uo_first_gap_min,
    uo_window_includes_first_event,
    (uo_max_gap_24hr_min > 360) AS uo_long_gap_gt_6h,
    (uo_max_gap_24hr_min > 720) AS uo_long_gap_gt_12h,
    (uo_tm_24hr BETWEEN 22 AND 30 AND (uo_max_gap_24hr_min > 720 OR uo_n_events_24hr < 2)) AS uo_score_uncertain
FROM rolled
ORDER BY patientunitstayid, chartoffset;

CREATE INDEX ON :"target_schema".urine_output_rate(patientunitstayid, chartoffset);
CREATE INDEX ON :"target_schema".urine_output_rate(patientunitstayid, hr);
