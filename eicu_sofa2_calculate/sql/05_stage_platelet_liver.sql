\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_stage_platelet_liver_raw CASCADE;

CREATE TEMP TABLE tmp_sofa2_platelet_all AS
SELECT
    l.patientunitstayid,
    l.labresultoffset,
    l.labresult::numeric AS platelet_value
FROM :"source_schema".lab l
WHERE l.labname = 'platelets x 1000'
  AND l.labresult IS NOT NULL;

CREATE INDEX ON tmp_sofa2_platelet_all(patientunitstayid, labresultoffset);

CREATE TEMP TABLE tmp_sofa2_platelet_valid AS
SELECT *
FROM tmp_sofa2_platelet_all
WHERE platelet_value BETWEEN 0 AND 1500;

CREATE INDEX ON tmp_sofa2_platelet_valid(patientunitstayid, labresultoffset);

CREATE TEMP TABLE tmp_sofa2_bilirubin_all_parsed AS
SELECT *
FROM (
    SELECT
        l.patientunitstayid,
        l.labresultoffset,
        CASE
            WHEN l.labresult IS NOT NULL THEN l.labresult::numeric
            WHEN btrim(l.labresulttext) ~ '^\s*<\s*([0-9]+(\.[0-9]+)?)\s*$'
                THEN regexp_replace(btrim(l.labresulttext), '^\s*<\s*([0-9]+(\.[0-9]+)?)\s*$', '\1')::numeric
            WHEN btrim(l.labresulttext) ~ '^\s*>\s*([0-9]+(\.[0-9]+)?)\s*$'
                THEN regexp_replace(btrim(l.labresulttext), '^\s*>\s*([0-9]+(\.[0-9]+)?)\s*$', '\1')::numeric
            WHEN l.labresult IS NULL
             AND btrim(l.labresulttext) ~ '^\s*([0-9]+(\.[0-9]+)?)\s*$'
                THEN btrim(l.labresulttext)::numeric
            ELSE NULL
        END AS bilirubin_value,
        CASE
            WHEN l.labresult IS NOT NULL THEN 'numeric_labresult'
            WHEN btrim(l.labresulttext) ~ '^\s*<\s*([0-9]+(\.[0-9]+)?)\s*$' THEN 'text_lt'
            WHEN btrim(l.labresulttext) ~ '^\s*>\s*([0-9]+(\.[0-9]+)?)\s*$' THEN 'text_gt'
            WHEN l.labresult IS NULL
             AND btrim(l.labresulttext) ~ '^\s*([0-9]+(\.[0-9]+)?)\s*$' THEN 'text_numeric'
            ELSE 'unparsed'
        END AS bilirubin_value_source
    FROM :"source_schema".lab l
    WHERE l.labname = 'total bilirubin'
) parsed;

CREATE INDEX ON tmp_sofa2_bilirubin_all_parsed(patientunitstayid, labresultoffset);

CREATE TEMP TABLE tmp_sofa2_bilirubin_parsed AS
SELECT *
FROM tmp_sofa2_bilirubin_all_parsed
WHERE bilirubin_value BETWEEN 0 AND 100;

CREATE INDEX ON tmp_sofa2_bilirubin_parsed(patientunitstayid, labresultoffset);

CREATE TEMP TABLE tmp_sofa2_platelet_strict AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    p.platelet_value AS platelet_min_strict24,
    p.labresultoffset AS platelet_offset_strict24
FROM :"target_schema".sofa2_hourly_grid g
JOIN tmp_sofa2_platelet_valid p
  ON p.patientunitstayid = g.patientunitstayid
 AND p.labresultoffset > g.hour_endoffset - 60
 AND p.labresultoffset <= g.hour_endoffset
ORDER BY g.patientunitstayid, g.hr, p.platelet_value ASC, p.labresultoffset DESC;

CREATE UNIQUE INDEX ON tmp_sofa2_platelet_strict(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_platelet_48 AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    p.platelet_value AS platelet_min_lab48_rescue,
    p.labresultoffset AS platelet_offset_lab48_rescue
FROM :"target_schema".sofa2_hourly_grid g
JOIN tmp_sofa2_platelet_valid p
  ON p.patientunitstayid = g.patientunitstayid
 AND p.labresultoffset > g.hour_endoffset - 2880
 AND p.labresultoffset <= g.hour_endoffset
ORDER BY g.patientunitstayid, g.hr, p.platelet_value ASC, p.labresultoffset DESC;

CREATE UNIQUE INDEX ON tmp_sofa2_platelet_48(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_bilirubin_strict AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    b.bilirubin_value AS bilirubin_max_strict24,
    b.labresultoffset AS bilirubin_offset_strict24,
    b.bilirubin_value_source AS bilirubin_value_source_strict24
FROM :"target_schema".sofa2_hourly_grid g
JOIN tmp_sofa2_bilirubin_parsed b
  ON b.patientunitstayid = g.patientunitstayid
 AND b.labresultoffset > g.hour_endoffset - 60
 AND b.labresultoffset <= g.hour_endoffset
ORDER BY g.patientunitstayid, g.hr, b.bilirubin_value DESC, b.labresultoffset DESC;

CREATE UNIQUE INDEX ON tmp_sofa2_bilirubin_strict(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_bilirubin_48 AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    b.bilirubin_value AS bilirubin_max_lab48_rescue,
    b.labresultoffset AS bilirubin_offset_lab48_rescue,
    b.bilirubin_value_source AS bilirubin_value_source_lab48_rescue
FROM :"target_schema".sofa2_hourly_grid g
JOIN tmp_sofa2_bilirubin_parsed b
  ON b.patientunitstayid = g.patientunitstayid
 AND b.labresultoffset > g.hour_endoffset - 2880
 AND b.labresultoffset <= g.hour_endoffset
ORDER BY g.patientunitstayid, g.hr, b.bilirubin_value DESC, b.labresultoffset DESC;

CREATE UNIQUE INDEX ON tmp_sofa2_bilirubin_48(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_platelet_audit_48 AS
SELECT
    g.patientunitstayid,
    g.hr,
    COUNT(*) FILTER (WHERE p.platelet_value NOT BETWEEN 0 AND 1500) AS platelet_outside_valid_range_count,
    COALESCE(BOOL_OR(p.platelet_value > 1500), FALSE) AS platelet_high_outlier_excluded
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_platelet_all p
  ON p.patientunitstayid = g.patientunitstayid
 AND p.labresultoffset > g.hour_endoffset - 2880
 AND p.labresultoffset <= g.hour_endoffset
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_platelet_audit_48(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_bilirubin_audit_48 AS
SELECT
    g.patientunitstayid,
    g.hr,
    COALESCE(BOOL_OR(b.bilirubin_value > 30), FALSE) AS bilirubin_high_extreme_flag,
    COUNT(*) FILTER (WHERE b.bilirubin_value_source = 'unparsed') AS bilirubin_unparsed_text_count
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_bilirubin_all_parsed b
  ON b.patientunitstayid = g.patientunitstayid
 AND b.labresultoffset > g.hour_endoffset - 2880
 AND b.labresultoffset <= g.hour_endoffset
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_bilirubin_audit_48(patientunitstayid, hr);

CREATE TABLE :"target_schema".sofa2_stage_platelet_liver_raw AS
SELECT
    g.patientunitstayid,
    g.hr,
    g.hour_startoffset,
    g.hour_endoffset,
    ps.platelet_min_strict24,
    ps.platelet_offset_strict24,
    p48.platelet_min_lab48_rescue,
    p48.platelet_offset_lab48_rescue,
    bs.bilirubin_max_strict24,
    bs.bilirubin_offset_strict24,
    bs.bilirubin_value_source_strict24,
    b48.bilirubin_max_lab48_rescue,
    b48.bilirubin_offset_lab48_rescue,
    b48.bilirubin_value_source_lab48_rescue,
    CASE
        WHEN ps.platelet_min_strict24 IS NULL THEN NULL
        WHEN ps.platelet_min_strict24 <= 50 THEN 4
        WHEN ps.platelet_min_strict24 <= 80 THEN 3
        WHEN ps.platelet_min_strict24 <= 100 THEN 2
        WHEN ps.platelet_min_strict24 <= 150 THEN 1
        ELSE 0
    END AS hemostasis_hourly_strict24,
    CASE
        WHEN p48.platelet_min_lab48_rescue IS NULL THEN NULL
        WHEN p48.platelet_min_lab48_rescue <= 50 THEN 4
        WHEN p48.platelet_min_lab48_rescue <= 80 THEN 3
        WHEN p48.platelet_min_lab48_rescue <= 100 THEN 2
        WHEN p48.platelet_min_lab48_rescue <= 150 THEN 1
        ELSE 0
    END AS hemostasis_hourly_full48_exploratory,
    CASE
        WHEN bs.bilirubin_max_strict24 IS NULL THEN NULL
        WHEN bs.bilirubin_max_strict24 > 12 THEN 4
        WHEN bs.bilirubin_max_strict24 > 6 THEN 3
        WHEN bs.bilirubin_max_strict24 > 3 THEN 2
        WHEN bs.bilirubin_max_strict24 > 1.2 THEN 1
        ELSE 0
    END AS liver_hourly_strict24,
    CASE
        WHEN b48.bilirubin_max_lab48_rescue IS NULL THEN NULL
        WHEN b48.bilirubin_max_lab48_rescue > 12 THEN 4
        WHEN b48.bilirubin_max_lab48_rescue > 6 THEN 3
        WHEN b48.bilirubin_max_lab48_rescue > 3 THEN 2
        WHEN b48.bilirubin_max_lab48_rescue > 1.2 THEN 1
        ELSE 0
    END AS liver_hourly_full48_exploratory,
    (ps.platelet_min_strict24 IS NOT NULL) AS platelet_strict_observed,
    (bs.bilirubin_max_strict24 IS NOT NULL) AS bilirubin_strict_observed,
    COALESCE(ps.platelet_min_strict24 = 0 OR p48.platelet_min_lab48_rescue = 0, FALSE) AS platelet_zero_flag,
    COALESCE(bs.bilirubin_max_strict24 = 0 OR b48.bilirubin_max_lab48_rescue = 0, FALSE) AS bilirubin_zero_flag,
    COALESCE(
        bs.bilirubin_value_source_strict24 IN ('text_lt', 'text_gt', 'text_numeric')
        OR b48.bilirubin_value_source_lab48_rescue IN ('text_lt', 'text_gt', 'text_numeric'),
        FALSE
    ) AS bilirubin_censored_text_flag,
    COALESCE(
        bs.bilirubin_value_source_strict24 = 'text_lt'
        OR b48.bilirubin_value_source_lab48_rescue = 'text_lt',
        FALSE
    ) AS bilirubin_text_lt_flag,
    COALESCE(
        bs.bilirubin_value_source_strict24 = 'text_gt'
        OR b48.bilirubin_value_source_lab48_rescue = 'text_gt',
        FALSE
    ) AS bilirubin_text_gt_flag,
    COALESCE(pa.platelet_high_outlier_excluded, FALSE) AS platelet_high_outlier_excluded,
    COALESCE(pa.platelet_outside_valid_range_count, 0) AS platelet_outside_valid_range_count,
    COALESCE(ba.bilirubin_high_extreme_flag, FALSE) AS bilirubin_high_extreme_flag,
    COALESCE(ba.bilirubin_unparsed_text_count, 0) AS bilirubin_unparsed_text_count
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_platelet_strict ps USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_platelet_48 p48 USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_bilirubin_strict bs USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_bilirubin_48 b48 USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_platelet_audit_48 pa USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_bilirubin_audit_48 ba USING (patientunitstayid, hr);

ALTER TABLE :"target_schema".sofa2_stage_platelet_liver_raw
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_stage_platelet_liver_raw_patient_idx
    ON :"target_schema".sofa2_stage_platelet_liver_raw(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_stage_platelet_liver_raw IS
    'SOFA-2 platelet/liver per-hour raw evidence and raw scores. Strict evidence is current-hour only; rolling 24h and lab48 rescue selection are built in 08_build_hourly_scores.sql.';
