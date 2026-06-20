\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_stage_resp_oxygenation CASCADE;

CREATE TEMP TABLE tmp_sofa2_resp_pao2 AS
SELECT
    l.patientunitstayid,
    CASE WHEN l.labresultoffset = 0 THEN 0 ELSE GREATEST(CEIL(l.labresultoffset / 60.0)::int - 1, 0) END AS hr,
    l.labresultoffset AS chartoffset,
    l.labresult::numeric AS pao2,
    'lab'::text AS pao2_source
FROM :"source_schema".lab l
WHERE lower(l.labname) = 'pao2'
  AND l.labtypeid = 7
  AND l.labresult BETWEEN 20 AND 700
  AND l.labresultoffset BETWEEN 0 AND (:max_hour + 1) * 60;

CREATE INDEX ON tmp_sofa2_resp_pao2(patientunitstayid, hr);
CREATE INDEX ON tmp_sofa2_resp_pao2(patientunitstayid, chartoffset);

CREATE TEMP TABLE tmp_sofa2_resp_fio2 AS
WITH lab_fio2 AS (
    SELECT
        l.patientunitstayid,
        CASE WHEN l.labresultoffset = 0 THEN 0 ELSE GREATEST(CEIL(l.labresultoffset / 60.0)::int - 1, 0) END AS hr,
        l.labresultoffset AS chartoffset,
        CASE
            WHEN l.labresult BETWEEN 21 AND 100 THEN l.labresult::numeric / 100.0
            WHEN l.labresult BETWEEN 0.21 AND 1 THEN l.labresult::numeric
            ELSE NULL
        END AS fio2,
        'lab'::text AS fio2_source,
        1 AS source_priority
    FROM :"source_schema".lab l
    WHERE lower(l.labname) = 'fio2'
      AND l.labtypeid = 7
      AND l.labresultoffset BETWEEN 0 AND (:max_hour + 1) * 60
),
pivoted_bg_fio2 AS (
    SELECT
        b.patientunitstayid,
        CASE WHEN b.chartoffset = 0 THEN 0 ELSE GREATEST(CEIL(b.chartoffset / 60.0)::int - 1, 0) END AS hr,
        b.chartoffset,
        CASE
            WHEN b.fio2 BETWEEN 21 AND 100 THEN b.fio2::numeric / 100.0
            WHEN b.fio2 BETWEEN 0.21 AND 1 THEN b.fio2::numeric
            ELSE NULL
        END AS fio2,
        'pivoted_bg'::text AS fio2_source,
        2 AS source_priority
    FROM :"source_schema".pivoted_bg b
    WHERE b.fio2 IS NOT NULL
      AND b.chartoffset BETWEEN 0 AND (:max_hour + 1) * 60
),
respchart_fio2 AS (
    SELECT
        r.patientunitstayid,
        CASE WHEN r.respchartoffset = 0 THEN 0 ELSE GREATEST(CEIL(r.respchartoffset / 60.0)::int - 1, 0) END AS hr,
        r.respchartoffset AS chartoffset,
        CASE
            WHEN btrim(r.respchartvalue) ~ '^[-+]?[0-9]+(\.[0-9]+)?$'
             AND btrim(r.respchartvalue)::numeric BETWEEN 21 AND 100
                THEN btrim(r.respchartvalue)::numeric / 100.0
            WHEN btrim(r.respchartvalue) ~ '^[-+]?[0-9]+(\.[0-9]+)?$'
             AND btrim(r.respchartvalue)::numeric BETWEEN 0.21 AND 1
                THEN btrim(r.respchartvalue)::numeric
            ELSE NULL
        END AS fio2,
        'respiratorycharting'::text AS fio2_source,
        3 AS source_priority
    FROM :"source_schema".respiratorycharting r
    WHERE lower(r.respchartvaluelabel) IN ('fio2', 'fio2 (%)', 'set fraction of inspired oxygen (fio2)')
      AND r.respchartoffset BETWEEN 0 AND (:max_hour + 1) * 60
)
SELECT *
FROM (
    SELECT * FROM lab_fio2
    UNION ALL SELECT * FROM pivoted_bg_fio2
    UNION ALL SELECT * FROM respchart_fio2
) x
WHERE fio2 BETWEEN 0.21 AND 1;

CREATE INDEX ON tmp_sofa2_resp_fio2(patientunitstayid, hr);
CREATE INDEX ON tmp_sofa2_resp_fio2(patientunitstayid, chartoffset);

CREATE TEMP TABLE tmp_sofa2_resp_spo2 AS
WITH vitalperiodic_spo2 AS (
    SELECT
        v.patientunitstayid,
        CASE WHEN v.observationoffset = 0 THEN 0 ELSE GREATEST(CEIL(v.observationoffset / 60.0)::int - 1, 0) END AS hr,
        v.observationoffset AS chartoffset,
        v.sao2::numeric AS spo2,
        'vitalperiodic'::text AS spo2_source,
        1 AS source_priority
    FROM :"source_schema".vitalperiodic v
    WHERE v.sao2 BETWEEN 50 AND 100
      AND v.observationoffset BETWEEN 0 AND (:max_hour + 1) * 60
),
pivoted_vital_spo2 AS (
    SELECT
        pv.patientunitstayid,
        CASE WHEN pv.chartoffset = 0 THEN 0 ELSE GREATEST(CEIL(pv.chartoffset / 60.0)::int - 1, 0) END AS hr,
        pv.chartoffset,
        pv.spo2::numeric AS spo2,
        'pivoted_vital'::text AS spo2_source,
        2 AS source_priority
    FROM :"source_schema".pivoted_vital pv
    WHERE pv.spo2 BETWEEN 50 AND 100
      AND pv.chartoffset BETWEEN 0 AND (:max_hour + 1) * 60
),
respchart_spo2 AS (
    SELECT
        r.patientunitstayid,
        CASE WHEN r.respchartoffset = 0 THEN 0 ELSE GREATEST(CEIL(r.respchartoffset / 60.0)::int - 1, 0) END AS hr,
        r.respchartoffset AS chartoffset,
        btrim(r.respchartvalue)::numeric AS spo2,
        'respiratorycharting'::text AS spo2_source,
        3 AS source_priority
    FROM :"source_schema".respiratorycharting r
    WHERE lower(r.respchartvaluelabel) IN ('sao2', 'spo2', 'o2 saturation')
      AND btrim(r.respchartvalue) ~ '^[-+]?[0-9]+(\.[0-9]+)?$'
      AND btrim(r.respchartvalue)::numeric BETWEEN 50 AND 100
      AND r.respchartoffset BETWEEN 0 AND (:max_hour + 1) * 60
)
SELECT *
FROM vitalperiodic_spo2
UNION ALL SELECT * FROM pivoted_vital_spo2
UNION ALL SELECT * FROM respchart_spo2;

CREATE INDEX ON tmp_sofa2_resp_spo2(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_resp_latest_pao2 AS
SELECT DISTINCT ON (patientunitstayid, hr)
    patientunitstayid,
    hr,
    chartoffset AS pao2_offset,
    pao2,
    pao2_source
FROM tmp_sofa2_resp_pao2
ORDER BY patientunitstayid, hr, chartoffset DESC;

CREATE UNIQUE INDEX ON tmp_sofa2_resp_latest_pao2(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_resp_latest_fio2 AS
SELECT DISTINCT ON (patientunitstayid, hr)
    patientunitstayid,
    hr,
    chartoffset AS fio2_offset,
    fio2,
    fio2_source
FROM tmp_sofa2_resp_fio2
ORDER BY patientunitstayid, hr, chartoffset DESC, source_priority ASC;

CREATE UNIQUE INDEX ON tmp_sofa2_resp_latest_fio2(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_resp_latest_spo2 AS
SELECT DISTINCT ON (patientunitstayid, hr)
    patientunitstayid,
    hr,
    chartoffset AS spo2_offset,
    spo2,
    spo2_source
FROM tmp_sofa2_resp_spo2
ORDER BY patientunitstayid, hr, chartoffset DESC, source_priority ASC;

CREATE UNIQUE INDEX ON tmp_sofa2_resp_latest_spo2(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_resp_pf_same_offset AS
WITH lab_pair AS (
    SELECT
        l.patientunitstayid,
        CASE WHEN l.labresultoffset = 0 THEN 0 ELSE GREATEST(CEIL(l.labresultoffset / 60.0)::int - 1, 0) END AS hr,
        l.labresultoffset,
        MAX(l.labresult) FILTER (
            WHERE lower(l.labname) = 'pao2'
              AND l.labresult BETWEEN 20 AND 700
        ) AS pao2,
        MAX(CASE
            WHEN lower(l.labname) = 'fio2' AND l.labresult BETWEEN 21 AND 100 THEN l.labresult / 100.0
            WHEN lower(l.labname) = 'fio2' AND l.labresult BETWEEN 0.21 AND 1 THEN l.labresult
            ELSE NULL
        END) AS fio2
    FROM :"source_schema".lab l
    WHERE l.labtypeid = 7
      AND lower(l.labname) IN ('pao2', 'fio2')
      AND l.labresultoffset BETWEEN 0 AND (:max_hour + 1) * 60
    GROUP BY l.patientunitstayid, l.labresultoffset
    HAVING COUNT(*) FILTER (
               WHERE lower(l.labname) = 'pao2'
                 AND l.labresult BETWEEN 20 AND 700
           ) = 1
       AND COUNT(*) FILTER (
               WHERE lower(l.labname) = 'fio2'
                 AND (
                     l.labresult BETWEEN 21 AND 100
                     OR l.labresult BETWEEN 0.21 AND 1
                 )
           ) = 1
)
SELECT DISTINCT ON (patientunitstayid, hr)
    patientunitstayid,
    hr,
    pao2 / fio2 AS pf_same_offset,
    labresultoffset AS pf_same_offset_offset
FROM lab_pair
WHERE pao2 IS NOT NULL
  AND fio2 IS NOT NULL
ORDER BY patientunitstayid, hr, pao2 / fio2 ASC, labresultoffset DESC;

CREATE UNIQUE INDEX ON tmp_sofa2_resp_pf_same_offset(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_resp_pf_rescue_120m AS
WITH resp_fio2 AS (
    SELECT *
    FROM tmp_sofa2_resp_fio2
    WHERE fio2_source = 'respiratorycharting'
),
pairs AS (
    SELECT
        p.patientunitstayid,
        p.hr,
        ABS(f.chartoffset - p.chartoffset) AS pf_rescue_gap_min,
        p.pao2 / f.fio2 AS pf_rescue_120m
    FROM tmp_sofa2_resp_pao2 p
    JOIN resp_fio2 f
      ON f.patientunitstayid = p.patientunitstayid
     AND f.chartoffset BETWEEN p.chartoffset - 120 AND p.chartoffset + 120
)
SELECT DISTINCT ON (patientunitstayid, hr)
    patientunitstayid,
    hr,
    pf_rescue_120m,
    pf_rescue_gap_min
FROM pairs
ORDER BY patientunitstayid, hr, pf_rescue_120m ASC, pf_rescue_gap_min ASC;

CREATE UNIQUE INDEX ON tmp_sofa2_resp_pf_rescue_120m(patientunitstayid, hr);

CREATE TABLE :"target_schema".sofa2_stage_resp_oxygenation AS
SELECT
    g.patientunitstayid,
    g.hr,
    g.hour_startoffset,
    g.hour_endoffset,
    p.pao2,
    p.pao2_offset,
    p.pao2_source,
    f.fio2,
    f.fio2_offset,
    f.fio2_source,
    s.spo2 AS raw_spo2,
    s.spo2_offset,
    s.spo2_source,
    p.pao2 / f.fio2 AS pf_1h_latest,
    ABS(p.pao2_offset - f.fio2_offset) AS pf_1h_gap_min,
    s.spo2 / f.fio2 AS sf_1h_latest,
    ABS(s.spo2_offset - f.fio2_offset) AS sf_1h_gap_min,
    same_pf.pf_same_offset,
    same_pf.pf_same_offset_offset,
    (s.spo2 < 98) AS sf_eligible_spo2_lt98,
    (p.pao2 IS NULL AND f.fio2 IS NOT NULL AND s.spo2 IS NOT NULL AND s.spo2 < 98) AS sf_fallback_after_pf_missing,
    rescue.pf_rescue_120m,
    rescue.pf_rescue_gap_min,
    'mimic_like_1h_pf_sf'::text AS oxygenation_policy
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_resp_latest_pao2 p USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_resp_latest_fio2 f USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_resp_latest_spo2 s USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_resp_pf_same_offset same_pf USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_resp_pf_rescue_120m rescue USING (patientunitstayid, hr);

ALTER TABLE :"target_schema".sofa2_stage_resp_oxygenation
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_stage_resp_oxygenation_patient_idx
    ON :"target_schema".sofa2_stage_resp_oxygenation(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_stage_resp_oxygenation IS
    'SOFA-2 respiratory oxygenation artifact using default mimic_like_1h_pf_sf policy plus same-offset PF and 120m PF rescue comparators.';
