\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_stage_resp_support CASCADE;

CREATE TEMP TABLE tmp_sofa2_resp_support_events AS
WITH respiratorycare_events AS (
    SELECT
        r.patientunitstayid,
        CASE WHEN r.respcarestatusoffset = 0 THEN 0 ELSE GREATEST(CEIL(r.respcarestatusoffset / 60.0)::int - 1, 0) END AS hr,
        false AS support_vent_interval,
        (r.airwaytype IN ('Oral ETT', 'Nasal ETT')) AS support_intubated,
        (r.airwaytype = 'Tracheostomy') AS support_tracheostomy,
        false AS support_niv_cpap,
        false AS support_hfnc,
        (r.airwaytype IN ('Oral ETT', 'Nasal ETT', 'Tracheostomy')) AS source_respiratorycare_airway,
        false AS source_careplan,
        false AS source_treatment,
        false AS source_respchart_device,
        false AS source_pivoted_o2_device
    FROM :"source_schema".respiratorycare r
    WHERE r.respcarestatusoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND r.airwaytype IN ('Oral ETT', 'Nasal ETT', 'Tracheostomy')
),
careplan_events AS (
    SELECT
        c.patientunitstayid,
        CASE WHEN c.cplitemoffset = 0 THEN 0 ELSE GREATEST(CEIL(c.cplitemoffset / 60.0)::int - 1, 0) END AS hr,
        false AS support_vent_interval,
        (c.cplgroup = 'Airway' AND c.cplitemvalue LIKE 'Intubated/%') AS support_intubated,
        (c.cplgroup = 'Airway' AND c.cplitemvalue ILIKE '%trach%') AS support_tracheostomy,
        (c.cplgroup = 'Ventilation' AND c.cplitemvalue = 'Non-invasive ventilation') AS support_niv_cpap,
        false AS support_hfnc,
        false AS source_respiratorycare_airway,
        true AS source_careplan,
        false AS source_treatment,
        false AS source_respchart_device,
        false AS source_pivoted_o2_device
    FROM :"source_schema".careplangeneral c
    WHERE c.cplitemoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          (c.cplgroup = 'Airway' AND c.cplitemvalue LIKE 'Intubated/%')
          OR (c.cplgroup = 'Airway' AND c.cplitemvalue ILIKE '%trach%')
          OR (c.cplgroup = 'Ventilation' AND c.cplitemvalue = 'Non-invasive ventilation')
      )
),
treatment_events AS (
    SELECT
        t.patientunitstayid,
        CASE WHEN t.treatmentoffset = 0 THEN 0 ELSE GREATEST(CEIL(t.treatmentoffset / 60.0)::int - 1, 0) END AS hr,
        false AS support_vent_interval,
        (
            lower(t.treatmentstring) LIKE '%endotracheal tube%'
            OR lower(t.treatmentstring) LIKE '%intubat%'
            OR lower(t.treatmentstring) LIKE '%trach to vent%'
            OR lower(t.treatmentstring) LIKE '%trach to ventilator%'
        ) AS support_intubated,
        (
            (
                lower(t.treatmentstring) LIKE '%tracheostomy%'
                OR lower(t.treatmentstring) LIKE '%trach collar%'
                OR lower(t.treatmentstring) LIKE '%trach tube%'
                OR lower(t.treatmentstring) LIKE '%trach to vent%'
                OR lower(t.treatmentstring) LIKE '%trach to ventilator%'
            )
            AND lower(t.treatmentstring) NOT LIKE '%tracheal suctioning%'
            AND lower(t.treatmentstring) NOT LIKE '%not tracheostomy%'
            AND lower(t.treatmentstring) NOT LIKE '%repair of bronchus or trachea%'
            AND lower(t.treatmentstring) NOT LIKE '%tracheostomy|planned%'
            AND lower(t.treatmentstring) NOT LIKE '%tracheostomy|consider%'
        ) AS support_tracheostomy,
        (
            lower(t.treatmentstring) LIKE '%non-invasive ventilation%'
            OR lower(t.treatmentstring) LIKE '%cpap%'
            OR lower(t.treatmentstring) LIKE '%bipap%'
            OR lower(t.treatmentstring) LIKE '%bi-pap%'
        ) AS support_niv_cpap,
        false AS support_hfnc,
        false AS source_respiratorycare_airway,
        false AS source_careplan,
        true AS source_treatment,
        false AS source_respchart_device,
        false AS source_pivoted_o2_device
    FROM :"source_schema".treatment t
    WHERE t.treatmentoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          lower(t.treatmentstring) LIKE '%endotracheal tube%'
          OR lower(t.treatmentstring) LIKE '%intubat%'
          OR (
              (
                  lower(t.treatmentstring) LIKE '%tracheostomy%'
                  OR lower(t.treatmentstring) LIKE '%trach collar%'
                  OR lower(t.treatmentstring) LIKE '%trach tube%'
                  OR lower(t.treatmentstring) LIKE '%trach to vent%'
                  OR lower(t.treatmentstring) LIKE '%trach to ventilator%'
              )
              AND lower(t.treatmentstring) NOT LIKE '%tracheal suctioning%'
              AND lower(t.treatmentstring) NOT LIKE '%not tracheostomy%'
              AND lower(t.treatmentstring) NOT LIKE '%repair of bronchus or trachea%'
              AND lower(t.treatmentstring) NOT LIKE '%tracheostomy|planned%'
              AND lower(t.treatmentstring) NOT LIKE '%tracheostomy|consider%'
          )
          OR lower(t.treatmentstring) LIKE '%non-invasive ventilation%'
          OR lower(t.treatmentstring) LIKE '%cpap%'
          OR lower(t.treatmentstring) LIKE '%bipap%'
          OR lower(t.treatmentstring) LIKE '%bi-pap%'
      )
),
respchart_events AS (
    SELECT
        r.patientunitstayid,
        CASE WHEN r.respchartoffset = 0 THEN 0 ELSE GREATEST(CEIL(r.respchartoffset / 60.0)::int - 1, 0) END AS hr,
        false AS support_vent_interval,
        (lower(r.respchartvaluelabel) = 'o2 device' AND lower(r.respchartvalue) IN ('ventilator', 'ett')) AS support_intubated,
        (lower(r.respchartvaluelabel) = 'o2 device' AND lower(r.respchartvalue) LIKE '%trach%') AS support_tracheostomy,
        (
            (lower(r.respchartvaluelabel) = 'o2 device' AND lower(r.respchartvalue) IN ('bi-pap', 'bipap', 'cpap'))
            OR lower(r.respchartvaluelabel) IN ('cpap', 'peep/cpap')
        ) AS support_niv_cpap,
        (
            lower(r.respchartvaluelabel) = 'o2 device'
            AND (
                lower(r.respchartvalue) LIKE '%high flow nasal cannula%'
                OR lower(r.respchartvalue) LIKE '%heated high flow nasal cannula%'
                OR lower(r.respchartvalue) LIKE '%hfnc%'
            )
        ) AS support_hfnc,
        false AS source_respiratorycare_airway,
        false AS source_careplan,
        false AS source_treatment,
        true AS source_respchart_device,
        false AS source_pivoted_o2_device
    FROM :"source_schema".respiratorycharting r
    WHERE r.respchartoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          lower(r.respchartvaluelabel) = 'o2 device'
          OR lower(r.respchartvaluelabel) IN ('cpap', 'peep/cpap')
      )
),
pivoted_o2_events AS (
    SELECT
        o.patientunitstayid,
        CASE WHEN o.chartoffset = 0 THEN 0 ELSE GREATEST(CEIL(o.chartoffset / 60.0)::int - 1, 0) END AS hr,
        false AS support_vent_interval,
        (lower(o.o2_device) IN ('ventilator', 'vent', 'trach to vent')) AS support_intubated,
        (lower(o.o2_device) LIKE '%trach%') AS support_tracheostomy,
        (
            lower(o.o2_device) IN ('bipap/cpap', 'bipap', 'cpap', 'niv')
            OR lower(o.o2_device) LIKE '%bipap%'
            OR lower(o.o2_device) LIKE '%cpap%'
        ) AS support_niv_cpap,
        (
            lower(o.o2_device) IN ('hfnc', 'hhnfc', 'high flow')
            OR lower(o.o2_device) LIKE '%hfnc%'
            OR lower(o.o2_device) LIKE '%high flow%'
        ) AS support_hfnc,
        false AS source_respiratorycare_airway,
        false AS source_careplan,
        false AS source_treatment,
        false AS source_respchart_device,
        true AS source_pivoted_o2_device
    FROM :"source_schema".pivoted_o2 o
    WHERE o.chartoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND o.o2_device IS NOT NULL
      AND (
          lower(o.o2_device) IN ('ventilator', 'vent', 'trach to vent', 'bipap/cpap', 'bipap', 'cpap', 'niv', 'hfnc', 'hhnfc', 'high flow')
          OR lower(o.o2_device) LIKE '%trach%'
          OR lower(o.o2_device) LIKE '%bipap%'
          OR lower(o.o2_device) LIKE '%cpap%'
          OR lower(o.o2_device) LIKE '%hfnc%'
          OR lower(o.o2_device) LIKE '%high flow%'
      )
)
SELECT * FROM respiratorycare_events
UNION ALL SELECT * FROM careplan_events
UNION ALL SELECT * FROM treatment_events
UNION ALL SELECT * FROM respchart_events
UNION ALL SELECT * FROM pivoted_o2_events;

CREATE INDEX ON tmp_sofa2_resp_support_events(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_resp_ecmo_events AS
SELECT
    patientunitstayid,
    hr
FROM (
    SELECT
        o.patientunitstayid,
        CASE WHEN o.chartoffset = 0 THEN 0 ELSE GREATEST(CEIL(o.chartoffset / 60.0)::int - 1, 0) END AS hr
    FROM :"source_schema".pivoted_o2 o
    WHERE o.chartoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND o.o2_device IS NOT NULL
      AND lower(o.o2_device) LIKE '%ecmo%'

    UNION ALL

    SELECT
        n.patientunitstayid,
        CASE WHEN n.nursingchartoffset = 0 THEN 0 ELSE GREATEST(CEIL(n.nursingchartoffset / 60.0)::int - 1, 0) END AS hr
    FROM :"source_schema".nursecharting n
    WHERE n.nursingchartoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%ecmo%'
) e
GROUP BY patientunitstayid, hr;

CREATE UNIQUE INDEX ON tmp_sofa2_resp_ecmo_events(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_resp_vent_interval AS
SELECT
    g.patientunitstayid,
    g.hr,
    true AS support_vent_interval
FROM :"target_schema".sofa2_hourly_grid g
JOIN :"source_schema".respiratorycare r
  ON r.patientunitstayid = g.patientunitstayid
 AND r.ventstartoffset IS NOT NULL
 AND r.ventstartoffset <= g.hour_endoffset
 AND COALESCE(r.ventendoffset, (:max_hour + 1) * 60) >= g.hour_startoffset
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_resp_vent_interval(patientunitstayid, hr);

CREATE TABLE :"target_schema".sofa2_stage_resp_support AS
SELECT
    g.patientunitstayid,
    g.hr,
    g.hour_startoffset,
    g.hour_endoffset,
    COALESCE(vi.support_vent_interval, FALSE) AS support_vent_interval,
    COALESCE(BOOL_OR(e.support_intubated), FALSE) AS support_intubated,
    COALESCE(BOOL_OR(e.support_tracheostomy), FALSE) AS support_tracheostomy,
    COALESCE(BOOL_OR(e.support_niv_cpap), FALSE) AS support_niv_cpap,
    COALESCE(BOOL_OR(e.support_hfnc), FALSE) AS support_hfnc,
    FALSE AS support_long_term_home_ventilation,
    (
        COALESCE(vi.support_vent_interval, FALSE)
        OR COALESCE(BOOL_OR(e.support_intubated), FALSE)
        OR COALESCE(BOOL_OR(e.support_niv_cpap), FALSE)
        OR COALESCE(BOOL_OR(e.support_hfnc), FALSE)
    ) AS support_any_advanced,
    COALESCE(BOOL_OR(e.source_respiratorycare_airway), FALSE) AS source_respiratorycare_airway,
    COALESCE(vi.support_vent_interval, FALSE) AS source_respiratorycare_vent_interval,
    COALESCE(BOOL_OR(e.source_careplan), FALSE) AS source_careplan,
    COALESCE(BOOL_OR(e.source_treatment), FALSE) AS source_treatment,
    COALESCE(BOOL_OR(e.source_respchart_device), FALSE) AS source_respchart_device,
    COALESCE(BOOL_OR(e.source_pivoted_o2_device), FALSE) AS source_pivoted_o2_device,
    COALESCE(ecmo.patientunitstayid IS NOT NULL, FALSE) AS ecmo_any_evidence,
    FALSE AS ecmo_respiratory_override,
    COALESCE(ecmo.patientunitstayid IS NOT NULL, FALSE) AS ecmo_any_as_resp4_sensitivity,
    'multi_source_rawish_no_apache_default'::text AS support_source_policy,
    CASE
        WHEN COALESCE(vi.support_vent_interval, FALSE) THEN 'interval_plus_event_offset'
        WHEN COALESCE(BOOL_OR(e.support_intubated OR e.support_niv_cpap OR e.support_hfnc), FALSE) THEN 'event_offset_or_device_chart'
        WHEN COALESCE(BOOL_OR(e.support_tracheostomy), FALSE) THEN 'tracheostomy_provenance_only'
        ELSE 'no_support_evidence'
    END AS support_time_resolution
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_resp_vent_interval vi USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_resp_support_events e USING (patientunitstayid, hr)
LEFT JOIN tmp_sofa2_resp_ecmo_events ecmo USING (patientunitstayid, hr)
GROUP BY
    g.patientunitstayid,
    g.hr,
    g.hour_startoffset,
    g.hour_endoffset,
    vi.support_vent_interval,
    ecmo.patientunitstayid;

ALTER TABLE :"target_schema".sofa2_stage_resp_support
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_stage_resp_support_patient_idx
    ON :"target_schema".sofa2_stage_resp_support(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_stage_resp_support IS
    'SOFA-2 respiratory advanced ventilatory support artifact. APACHE day-level support is comparator only and not included in default support_any_advanced. Standalone tracheostomy/trach collar is provenance only; explicit ventilator/ETT, trach-to-vent, NIV/CPAP/BiPAP, HFNC, or ventilator interval is required for default advanced support.';
