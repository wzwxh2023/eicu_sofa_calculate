\ir 00_config.sql

-- Build one row per stay-hour with raw SOFA-1 inputs.
-- This mirrors `sql/eicu_sofa1_hourly_inputs.sql` from the benchmark project.

DROP TABLE IF EXISTS :"target_schema".sofa1_hourly_inputs CASCADE;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_cohort;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_grid;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_lab_valid;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_platelet_strict;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_bilirubin_strict;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_creatinine;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_platelet_48;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_bilirubin_48;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_pf_primary;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_resp_fio2;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_pao2;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_pf_rescue;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_resp_support;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_gcs;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_gcs_apache;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_map;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_vaso;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_lab48_boundary;

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_cohort AS
SELECT
    patientunitstayid,
    unitdischargeoffset,
    CASE WHEN admissionweight BETWEEN 20 AND 300 THEN admissionweight ELSE NULL END AS admissionweight
FROM :"source_schema".patient
ORDER BY patientunitstayid;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_cohort(patientunitstayid);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_grid AS
SELECT
    c.patientunitstayid,
    c.unitdischargeoffset,
    c.admissionweight,
    gs.hr,
    gs.hr * 60 AS startoffset,
    (gs.hr + 1) * 60 AS endoffset,
    (c.unitdischargeoffset IS NOT NULL AND c.unitdischargeoffset >= 1440) AS first_day_window_complete
FROM tmp_eicu_sofa1_hourly_cohort c
CROSS JOIN LATERAL generate_series(
    0,
    LEAST(
        :max_hour,
        GREATEST(0, COALESCE(CEIL(c.unitdischargeoffset / 60.0)::int - 1, 0))
    )
) AS gs(hr);
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_grid(patientunitstayid, hr);
CREATE INDEX ON tmp_eicu_sofa1_hourly_grid(patientunitstayid, startoffset, endoffset);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_lab_valid AS
SELECT
    l.patientunitstayid,
    l.labresultoffset,
    l.labname,
    l.labresult::numeric AS labresult
FROM :"source_schema".lab l
JOIN tmp_eicu_sofa1_hourly_cohort c USING (patientunitstayid)
WHERE l.labname IN ('platelets x 1000', 'total bilirubin', 'creatinine')
  AND (
      (l.labname = 'platelets x 1000' AND l.labresult BETWEEN 0 AND 1500)
      OR (l.labname = 'total bilirubin' AND l.labresult BETWEEN 0 AND 100)
      OR (l.labname = 'creatinine' AND l.labresult BETWEEN 0.05 AND 30)
  );
CREATE INDEX ON tmp_eicu_sofa1_hourly_lab_valid(patientunitstayid, labname, labresultoffset);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_platelet_strict AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    l.labresult AS platelet_min_strict24,
    l.labresultoffset AS platelet_offset_strict24
FROM tmp_eicu_sofa1_hourly_grid g
JOIN tmp_eicu_sofa1_hourly_lab_valid l
  ON l.patientunitstayid = g.patientunitstayid
 AND l.labname = 'platelets x 1000'
 AND (
     (g.hr = 0 AND l.labresultoffset BETWEEN 0 AND g.endoffset)
     OR (g.hr > 0 AND l.labresultoffset > g.startoffset AND l.labresultoffset <= g.endoffset)
 )
ORDER BY g.patientunitstayid, g.hr, l.labresult ASC, l.labresultoffset DESC;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_platelet_strict(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_bilirubin_strict AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    l.labresult AS bilirubin_max_strict24,
    l.labresultoffset AS bilirubin_offset_strict24
FROM tmp_eicu_sofa1_hourly_grid g
JOIN tmp_eicu_sofa1_hourly_lab_valid l
  ON l.patientunitstayid = g.patientunitstayid
 AND l.labname = 'total bilirubin'
 AND (
     (g.hr = 0 AND l.labresultoffset BETWEEN 0 AND g.endoffset)
     OR (g.hr > 0 AND l.labresultoffset > g.startoffset AND l.labresultoffset <= g.endoffset)
 )
ORDER BY g.patientunitstayid, g.hr, l.labresult DESC, l.labresultoffset DESC;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_bilirubin_strict(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_creatinine AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    l.labresult AS creatinine_max,
    l.labresultoffset AS creatinine_offset
FROM tmp_eicu_sofa1_hourly_grid g
JOIN tmp_eicu_sofa1_hourly_lab_valid l
  ON l.patientunitstayid = g.patientunitstayid
 AND l.labname = 'creatinine'
 AND (
     (g.hr = 0 AND l.labresultoffset BETWEEN 0 AND g.endoffset)
     OR (g.hr > 0 AND l.labresultoffset > g.startoffset AND l.labresultoffset <= g.endoffset)
 )
ORDER BY g.patientunitstayid, g.hr, l.labresult DESC, l.labresultoffset DESC;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_creatinine(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_platelet_48 AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    l.labresult AS platelet_min_lab48_candidate,
    l.labresultoffset AS platelet_offset_lab48_candidate
FROM tmp_eicu_sofa1_hourly_grid g
JOIN tmp_eicu_sofa1_hourly_lab_valid l
  ON l.patientunitstayid = g.patientunitstayid
 AND l.labname = 'platelets x 1000'
 AND l.labresultoffset > g.endoffset - 2880
 AND l.labresultoffset <= g.endoffset
ORDER BY g.patientunitstayid, g.hr, l.labresult ASC, l.labresultoffset DESC;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_platelet_48(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_bilirubin_48 AS
SELECT DISTINCT ON (g.patientunitstayid, g.hr)
    g.patientunitstayid,
    g.hr,
    l.labresult AS bilirubin_max_lab48_candidate,
    l.labresultoffset AS bilirubin_offset_lab48_candidate
FROM tmp_eicu_sofa1_hourly_grid g
JOIN tmp_eicu_sofa1_hourly_lab_valid l
  ON l.patientunitstayid = g.patientunitstayid
 AND l.labname = 'total bilirubin'
 AND l.labresultoffset > g.endoffset - 2880
 AND l.labresultoffset <= g.endoffset
ORDER BY g.patientunitstayid, g.hr, l.labresult DESC, l.labresultoffset DESC;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_bilirubin_48(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_pf_primary AS
WITH labpair AS (
    SELECT
        l.patientunitstayid,
        CASE WHEN l.labresultoffset = 0 THEN 0 ELSE GREATEST(CEIL(l.labresultoffset / 60.0)::int - 1, 0) END AS hr,
        l.labresultoffset,
        MAX(l.labresult) FILTER (
            WHERE lower(l.labname) = 'pao2'
              AND l.labresult BETWEEN 20 AND 700
        ) AS pao2,
        MAX(CASE
            WHEN lower(l.labname) = 'fio2' AND l.labresult BETWEEN 20 AND 100 THEN l.labresult / 100.0
            WHEN lower(l.labname) = 'fio2' AND l.labresult BETWEEN 0.2 AND 1 THEN l.labresult
            ELSE NULL
        END) AS fio2
    FROM :"source_schema".lab l
    JOIN tmp_eicu_sofa1_hourly_cohort c USING (patientunitstayid)
    WHERE l.labtypeid = 7
      AND lower(l.labname) IN ('pao2', 'fio2')
      AND l.labresultoffset BETWEEN 0 AND (:max_hour + 1) * 60
    GROUP BY l.patientunitstayid, l.labresultoffset
)
SELECT patientunitstayid, hr, MIN(pao2 / fio2) AS pf_primary
FROM labpair
WHERE pao2 IS NOT NULL
  AND fio2 IS NOT NULL
GROUP BY patientunitstayid, hr;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_pf_primary(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_resp_fio2 AS
WITH raw AS (
    SELECT
        r.patientunitstayid,
        r.respchartoffset AS chartoffset,
        trim(r.respchartvalue) AS value_text
    FROM :"source_schema".respiratorycharting r
    JOIN tmp_eicu_sofa1_hourly_cohort c USING (patientunitstayid)
    WHERE lower(r.respchartvaluelabel) IN ('fio2', 'fio2 (%)', 'set fraction of inspired oxygen (fio2)')
      AND trim(r.respchartvalue) ~ '^[-+]?[0-9]+(\.[0-9]+)?$'
      AND r.respchartoffset BETWEEN 0 AND (:max_hour + 1) * 60
),
cleaned AS (
    SELECT patientunitstayid, chartoffset, value_text::numeric AS value_num
    FROM raw
)
SELECT
    patientunitstayid,
    chartoffset,
    CASE
        WHEN value_num BETWEEN 21 AND 100 THEN value_num / 100.0
        WHEN value_num BETWEEN 0.21 AND 1 THEN value_num
        ELSE NULL
    END AS fio2
FROM cleaned
WHERE (value_num BETWEEN 21 AND 100) OR (value_num BETWEEN 0.21 AND 1);
CREATE INDEX ON tmp_eicu_sofa1_hourly_resp_fio2(patientunitstayid, chartoffset);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_pao2 AS
SELECT
    l.patientunitstayid,
    CASE WHEN l.labresultoffset = 0 THEN 0 ELSE GREATEST(CEIL(l.labresultoffset / 60.0)::int - 1, 0) END AS hr,
    l.labresultoffset AS chartoffset,
    l.labresult::numeric AS pao2
FROM :"source_schema".lab l
JOIN tmp_eicu_sofa1_hourly_cohort c USING (patientunitstayid)
WHERE l.labtypeid = 7
  AND lower(l.labname) = 'pao2'
  AND l.labresult BETWEEN 20 AND 700
  AND l.labresultoffset BETWEEN 0 AND (:max_hour + 1) * 60;
CREATE INDEX ON tmp_eicu_sofa1_hourly_pao2(patientunitstayid, chartoffset);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_pf_rescue AS
WITH pairs AS (
    SELECT
        p.patientunitstayid,
        p.hr,
        ABS(r.chartoffset - p.chartoffset) AS pf_rescue_gap_min,
        p.pao2 / r.fio2 AS pf_rescue_120m
    FROM tmp_eicu_sofa1_hourly_pao2 p
    JOIN tmp_eicu_sofa1_hourly_resp_fio2 r
      ON r.patientunitstayid = p.patientunitstayid
     AND r.chartoffset BETWEEN p.chartoffset - 120 AND p.chartoffset + 120
)
SELECT DISTINCT ON (patientunitstayid, hr)
    patientunitstayid,
    hr,
    pf_rescue_120m,
    pf_rescue_gap_min
FROM pairs
ORDER BY patientunitstayid, hr, pf_rescue_120m ASC, pf_rescue_gap_min ASC;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_pf_rescue(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_resp_support AS
WITH events AS (
    SELECT
        patientunitstayid,
        CASE WHEN respcarestatusoffset = 0 THEN 0 ELSE GREATEST(CEIL(respcarestatusoffset / 60.0)::int - 1, 0) END AS hr,
        TRUE AS support_respiratorycare_airway,
        FALSE AS support_careplan_intubated
    FROM :"source_schema".respiratorycare
    JOIN tmp_eicu_sofa1_hourly_cohort USING (patientunitstayid)
    WHERE respcarestatusoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND airwaytype IN ('Oral ETT', 'Nasal ETT', 'Tracheostomy')
    UNION ALL
    SELECT
        patientunitstayid,
        CASE WHEN cplitemoffset = 0 THEN 0 ELSE GREATEST(CEIL(cplitemoffset / 60.0)::int - 1, 0) END AS hr,
        FALSE,
        TRUE
    FROM :"source_schema".careplangeneral
    JOIN tmp_eicu_sofa1_hourly_cohort USING (patientunitstayid)
    WHERE cplitemoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND cplgroup = 'Airway'
      AND cplitemvalue LIKE 'Intubated/%'
)
SELECT
    g.patientunitstayid,
    g.hr,
    COALESCE(BOOL_OR(e.support_respiratorycare_airway), FALSE) AS support_respiratorycare_airway,
    COALESCE(BOOL_OR(e.support_careplan_intubated), FALSE) AS support_careplan_intubated,
    COALESCE(MAX(ap.oobintubday1), 0) = 1 AND g.hr BETWEEN 0 AND 23 AS support_apache_intubated,
    (
        COALESCE(BOOL_OR(e.support_respiratorycare_airway), FALSE)
        OR COALESCE(BOOL_OR(e.support_careplan_intubated), FALSE)
        OR (COALESCE(MAX(ap.oobintubday1), 0) = 1 AND g.hr BETWEEN 0 AND 23)
    ) AS strict_invasive_support
FROM tmp_eicu_sofa1_hourly_grid g
LEFT JOIN events e ON e.patientunitstayid = g.patientunitstayid AND e.hr = g.hr
LEFT JOIN :"source_schema".apachepredvar ap ON ap.patientunitstayid = g.patientunitstayid
GROUP BY g.patientunitstayid, g.hr;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_resp_support(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_gcs AS
WITH parts AS (
    SELECT
        p.patientunitstayid,
        CASE WHEN p.physicalexamoffset = 0 THEN 0 ELSE GREATEST(CEIL(p.physicalexamoffset / 60.0)::int - 1, 0) END AS hr,
        p.physicalexamoffset,
        MAX(p.physicalexamvalue::int) FILTER (
            WHERE p.physicalexampath LIKE '%/GCS/Eyes Score/%'
              AND p.physicalexamvalue ~ '^[0-9]+$'
              AND p.physicalexamvalue::int BETWEEN 1 AND 4
        ) AS eyes,
        MAX(p.physicalexamvalue::int) FILTER (
            WHERE p.physicalexampath LIKE '%/GCS/Verbal Score/%'
              AND p.physicalexamvalue ~ '^[0-9]+$'
              AND p.physicalexamvalue::int BETWEEN 1 AND 5
        ) AS verbal,
        MAX(p.physicalexamvalue::int) FILTER (
            WHERE p.physicalexampath LIKE '%/GCS/Motor Score/%'
              AND p.physicalexamvalue ~ '^[0-9]+$'
              AND p.physicalexamvalue::int BETWEEN 1 AND 6
        ) AS motor
    FROM :"source_schema".physicalexam p
    JOIN tmp_eicu_sofa1_hourly_cohort c USING (patientunitstayid)
    WHERE p.physicalexamoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND p.physicalexampath LIKE '%/GCS/%'
    GROUP BY p.patientunitstayid, p.physicalexamoffset
),
scores AS (
    SELECT patientunitstayid, hr, physicalexamoffset, eyes + verbal + motor AS gcs_primary
    FROM parts
    WHERE eyes IS NOT NULL
      AND verbal IS NOT NULL
      AND motor IS NOT NULL
)
SELECT DISTINCT ON (patientunitstayid, hr)
    patientunitstayid,
    hr,
    gcs_primary,
    physicalexamoffset AS gcs_primary_offset
FROM scores
ORDER BY patientunitstayid, hr, gcs_primary ASC, physicalexamoffset ASC;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_gcs(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_gcs_apache AS
SELECT
    patientunitstayid,
    day1eyes + day1verbal + day1motor AS gcs_apache
FROM :"source_schema".apachepredvar
JOIN tmp_eicu_sofa1_hourly_cohort USING (patientunitstayid)
WHERE day1eyes BETWEEN 1 AND 4
  AND day1verbal BETWEEN 1 AND 5
  AND day1motor BETWEEN 1 AND 6;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_gcs_apache(patientunitstayid);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_map AS
WITH maps AS (
    SELECT
        patientunitstayid,
        CASE WHEN observationoffset = 0 THEN 0 ELSE GREATEST(CEIL(observationoffset / 60.0)::int - 1, 0) END AS hr,
        noninvasivemean AS map_value
    FROM :"source_schema".vitalaperiodic
    JOIN tmp_eicu_sofa1_hourly_cohort USING (patientunitstayid)
    WHERE observationoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND noninvasivemean BETWEEN 20 AND 200
    UNION ALL
    SELECT
        patientunitstayid,
        CASE WHEN observationoffset = 0 THEN 0 ELSE GREATEST(CEIL(observationoffset / 60.0)::int - 1, 0) END AS hr,
        systemicmean AS map_value
    FROM :"source_schema".vitalperiodic
    JOIN tmp_eicu_sofa1_hourly_cohort USING (patientunitstayid)
    WHERE observationoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND systemicmean BETWEEN 20 AND 200
)
SELECT patientunitstayid, hr, MIN(map_value) AS map_min
FROM maps
GROUP BY patientunitstayid, hr;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_map(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_vaso AS
WITH raw AS (
    SELECT
        i.patientunitstayid,
        lower(i.drugname) AS drugname,
        i.infusionoffset,
        i.ctid AS source_ctid,
        trim(i.drugrate) AS drugrate_text,
        CASE
            WHEN trim(i.drugrate) ~ '^[-+]?[0-9]*\.?[0-9]+$' THEN trim(i.drugrate)::numeric
            ELSE NULL
        END AS drugrate_num,
        c.admissionweight AS weight_kg
    FROM :"source_schema".infusiondrug i
    JOIN tmp_eicu_sofa1_hourly_cohort c USING (patientunitstayid)
    WHERE i.infusionoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          lower(i.drugname) LIKE '%norepinephrine%'
          OR lower(i.drugname) LIKE '%epinephrine%'
          OR lower(i.drugname) LIKE '%dopamine%'
          OR lower(i.drugname) LIKE '%dobutamin%'
      )
),
classified AS (
    SELECT
        *,
        CASE
            WHEN drugname LIKE '%norepinephrine%' THEN 'norepinephrine'
            WHEN drugname LIKE '%epinephrine%' THEN 'epinephrine'
            WHEN drugname LIKE '%dopamine%' THEN 'dopamine'
            WHEN drugname LIKE '%dobutamin%' THEN 'dobutamine'
            ELSE NULL
        END AS drug_class,
        CASE
            WHEN drugrate_num IS NOT NULL AND drugrate_num > 0 AND drugname LIKE '%mcg/kg/min%' THEN drugrate_num
            WHEN drugrate_num IS NOT NULL AND drugrate_num > 0 AND drugname LIKE '%mcg/min%'
              AND drugname NOT LIKE '%mcg/kg/min%'
              AND weight_kg IS NOT NULL THEN drugrate_num / weight_kg
            ELSE NULL
        END AS rate_mcgkgmin,
        (drugrate_num IS NOT NULL AND drugrate_num > 0) AS positive_rate,
        (drugrate_num = 0 OR lower(drugrate_text) IN ('off', 'stop', 'stopped')) AS stop_event,
        CASE
            WHEN drugname LIKE '%ml/hr%' THEN TRUE
            WHEN drugname LIKE '%mcg/kg/min%' THEN FALSE
            WHEN drugname LIKE '%mcg/min%' AND weight_kg IS NOT NULL THEN FALSE
            WHEN drugname LIKE '%mcg/min%' AND weight_kg IS NULL THEN TRUE
            ELSE TRUE
        END AS unscored_unit
    FROM raw
),
ordered AS (
    SELECT
        *,
        LEAD(infusionoffset) OVER (PARTITION BY patientunitstayid, drug_class ORDER BY infusionoffset, source_ctid) AS next_offset
    FROM classified
    WHERE drug_class IS NOT NULL
      AND (positive_rate OR stop_event)
),
intervals AS (
    SELECT
        patientunitstayid,
        drug_class,
        infusionoffset AS startoffset,
        COALESCE(next_offset, (:max_hour + 1) * 60 + 1) AS stopoffset,
        rate_mcgkgmin,
        unscored_unit,
        (drug_class IN ('dopamine', 'epinephrine', 'norepinephrine') AND rate_mcgkgmin IS NULL) AS dose_unknown
    FROM ordered
    WHERE positive_rate
)
SELECT
    g.patientunitstayid,
    g.hr,
    MAX(i.rate_mcgkgmin) FILTER (WHERE i.drug_class = 'dopamine') AS dopamine_max,
    MAX(i.rate_mcgkgmin) FILTER (WHERE i.drug_class = 'epinephrine') AS epinephrine_max,
    MAX(i.rate_mcgkgmin) FILTER (WHERE i.drug_class = 'norepinephrine') AS norepinephrine_max,
    COALESCE(BOOL_OR(i.drug_class = 'dobutamine'), FALSE) AS dobutamine_any,
    COALESCE(BOOL_OR(i.drug_class IN ('dopamine', 'epinephrine', 'norepinephrine', 'dobutamine')), FALSE) AS any_sofa_vaso,
    COALESCE(BOOL_OR(i.unscored_unit), FALSE) AS vaso_unscored_unit_any,
    COALESCE(BOOL_OR(i.dose_unknown), FALSE) AS vaso_dose_unknown_any,
    COALESCE(BOOL_OR(i.dose_unknown AND i.drug_class = 'dopamine'), FALSE) AS dopamine_dose_unknown_any,
    COALESCE(BOOL_OR(i.dose_unknown AND i.drug_class = 'epinephrine'), FALSE) AS epinephrine_dose_unknown_any,
    COALESCE(BOOL_OR(i.dose_unknown AND i.drug_class = 'norepinephrine'), FALSE) AS norepinephrine_dose_unknown_any
FROM tmp_eicu_sofa1_hourly_grid g
LEFT JOIN intervals i
  ON i.patientunitstayid = g.patientunitstayid
 AND i.startoffset < g.endoffset
 AND i.stopoffset > g.startoffset
GROUP BY g.patientunitstayid, g.hr;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_vaso(patientunitstayid, hr);

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_lab48_boundary AS
SELECT
    g.patientunitstayid,
    g.hr,
    COUNT(*) FILTER (WHERE l.labname = 'platelets x 1000') AS platelet_lab48_lower_boundary_count,
    COUNT(*) FILTER (WHERE l.labname = 'total bilirubin') AS bilirubin_lab48_lower_boundary_count
FROM tmp_eicu_sofa1_hourly_grid g
LEFT JOIN tmp_eicu_sofa1_hourly_lab_valid l
  ON l.patientunitstayid = g.patientunitstayid
 AND l.labresultoffset = g.endoffset - 2880
 AND l.labname IN ('platelets x 1000', 'total bilirubin')
GROUP BY g.patientunitstayid, g.hr;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_lab48_boundary(patientunitstayid, hr);

CREATE TABLE :"target_schema".sofa1_hourly_inputs AS
SELECT
    g.patientunitstayid,
    g.unitdischargeoffset,
    g.hr,
    g.startoffset,
    g.endoffset,
    g.first_day_window_complete,
    pf.pf_primary,
    pr.pf_rescue_120m,
    pr.pf_rescue_gap_min,
    rs.strict_invasive_support,
    rs.support_respiratorycare_airway,
    rs.support_careplan_intubated,
    rs.support_apache_intubated,
    gc.gcs_primary,
    gc.gcs_primary_offset,
    ga.gcs_apache,
    ps.platelet_min_strict24,
    ps.platelet_offset_strict24,
    p48.platelet_min_lab48_candidate,
    p48.platelet_offset_lab48_candidate,
    bs.bilirubin_max_strict24,
    bs.bilirubin_offset_strict24,
    b48.bilirubin_max_lab48_candidate,
    b48.bilirubin_offset_lab48_candidate,
    cr.creatinine_max,
    cr.creatinine_offset,
    mp.map_min,
    va.dopamine_max,
    va.epinephrine_max,
    va.norepinephrine_max,
    COALESCE(va.dobutamine_any, FALSE) AS dobutamine_any,
    COALESCE(va.any_sofa_vaso, FALSE) AS any_sofa_vaso,
    COALESCE(va.vaso_unscored_unit_any, FALSE) AS vaso_unscored_unit_any,
    COALESCE(va.vaso_dose_unknown_any, FALSE) AS vaso_dose_unknown_any,
    COALESCE(va.dopamine_dose_unknown_any, FALSE) AS dopamine_dose_unknown_any,
    COALESCE(va.epinephrine_dose_unknown_any, FALSE) AS epinephrine_dose_unknown_any,
    COALESCE(va.norepinephrine_dose_unknown_any, FALSE) AS norepinephrine_dose_unknown_any,
    COALESCE(lb.platelet_lab48_lower_boundary_count, 0) AS platelet_lab48_lower_boundary_count,
    COALESCE(lb.bilirubin_lab48_lower_boundary_count, 0) AS bilirubin_lab48_lower_boundary_count
FROM tmp_eicu_sofa1_hourly_grid g
LEFT JOIN tmp_eicu_sofa1_hourly_pf_primary pf USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_pf_rescue pr USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_resp_support rs USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_gcs gc USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_gcs_apache ga USING (patientunitstayid)
LEFT JOIN tmp_eicu_sofa1_hourly_platelet_strict ps USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_platelet_48 p48 USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_bilirubin_strict bs USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_bilirubin_48 b48 USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_creatinine cr USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_map mp USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_vaso va USING (patientunitstayid, hr)
LEFT JOIN tmp_eicu_sofa1_hourly_lab48_boundary lb USING (patientunitstayid, hr)
ORDER BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON :"target_schema".sofa1_hourly_inputs(patientunitstayid, hr);
