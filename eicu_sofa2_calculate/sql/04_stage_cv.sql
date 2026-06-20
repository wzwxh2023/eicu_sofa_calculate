\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_stage_cv_raw CASCADE;

CREATE TEMP TABLE tmp_sofa2_cv_map AS
WITH maps AS (
    SELECT
        v.patientunitstayid,
        CASE WHEN v.observationoffset = 0 THEN 0 ELSE GREATEST(CEIL(v.observationoffset / 60.0)::int - 1, 0) END AS hr,
        v.noninvasivemean::numeric AS map_value,
        'vitalaperiodic_noninvasive'::text AS map_source
    FROM :"source_schema".vitalaperiodic v
    WHERE v.observationoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND v.noninvasivemean BETWEEN 20 AND 200
    UNION ALL
    SELECT
        v.patientunitstayid,
        CASE WHEN v.observationoffset = 0 THEN 0 ELSE GREATEST(CEIL(v.observationoffset / 60.0)::int - 1, 0) END AS hr,
        v.systemicmean::numeric AS map_value,
        'vitalperiodic_systemic'::text AS map_source
    FROM :"source_schema".vitalperiodic v
    WHERE v.observationoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND v.systemicmean BETWEEN 20 AND 200
),
ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY patientunitstayid, hr
            ORDER BY map_value ASC, CASE map_source WHEN 'vitalaperiodic_noninvasive' THEN 1 ELSE 2 END
        ) AS rn
    FROM maps
)
SELECT
    patientunitstayid,
    hr,
    map_value AS map_min,
    map_source
FROM ranked
WHERE rn = 1;

CREATE UNIQUE INDEX ON tmp_sofa2_cv_map(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_cv_vaso_intervals AS
WITH raw AS (
    SELECT
        i.patientunitstayid,
        i.infusionoffset,
        i.ctid AS source_ctid,
        lower(i.drugname) AS drugname_lower,
        trim(i.drugrate) AS drugrate_text,
        CASE
            WHEN trim(i.drugrate) ~ '^[-+]?[0-9]*\.?[0-9]+$' THEN trim(i.drugrate)::numeric
            ELSE NULL
        END AS drugrate_num,
        CASE
            WHEN p.admissionweight BETWEEN 20 AND 300 THEN p.admissionweight::numeric
            ELSE NULL
        END AS weight_kg
    FROM :"source_schema".infusiondrug i
    JOIN :"source_schema".patient p USING (patientunitstayid)
    WHERE i.infusionoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          lower(i.drugname) LIKE '%norepinephrine%'
          OR lower(i.drugname) LIKE '%levophed%'
          OR lower(i.drugname) LIKE '%epinephrine%'
          OR lower(i.drugname) LIKE '%adrenalin%'
          OR lower(i.drugname) LIKE '%dopamine%'
          OR lower(i.drugname) LIKE '%dobutamin%'
          OR lower(i.drugname) LIKE '%vasopressin%'
          OR lower(i.drugname) LIKE '%phenylephrine%'
          OR lower(i.drugname) LIKE '%neosynephrine%'
          OR lower(i.drugname) LIKE '%neo-synephrine%'
          OR lower(i.drugname) LIKE '%milrinone%'
      )
),
classified AS (
    SELECT
        *,
        CASE
            WHEN drugname_lower LIKE '%norepinephrine%' OR drugname_lower LIKE '%levophed%' THEN 'norepinephrine'
            WHEN drugname_lower LIKE '%epinephrine%' OR drugname_lower LIKE '%adrenalin%' THEN 'epinephrine'
            WHEN drugname_lower LIKE '%dopamine%' THEN 'dopamine'
            WHEN drugname_lower LIKE '%dobutamin%' THEN 'dobutamine'
            WHEN drugname_lower LIKE '%vasopressin%' THEN 'vasopressin'
            WHEN drugname_lower LIKE '%phenylephrine%' OR drugname_lower LIKE '%neosynephrine%' OR drugname_lower LIKE '%neo-synephrine%' THEN 'phenylephrine'
            WHEN drugname_lower LIKE '%milrinone%' THEN 'milrinone'
            ELSE NULL
        END AS drug_class,
        (drugrate_num IS NOT NULL AND drugrate_num > 0) AS positive_rate,
        (drugrate_num = 0 OR lower(drugrate_text) IN ('off', 'stop', 'stopped')) AS stop_event
    FROM raw
),
normalized AS (
    SELECT
        *,
        CASE
            WHEN drugrate_num IS NOT NULL
             AND drugrate_num > 0
             AND drugname_lower LIKE '%mcg/kg/min%' THEN drugrate_num
            WHEN drugrate_num IS NOT NULL
             AND drugrate_num > 0
             AND drugname_lower LIKE '%mcg/min%'
             AND drugname_lower NOT LIKE '%mcg/kg/min%'
             AND weight_kg IS NOT NULL THEN drugrate_num / weight_kg
            ELSE NULL
        END AS rate_mcgkgmin_raw,
        CASE
            WHEN drugname_lower LIKE '%mcg/kg/min%' THEN 'direct_mcgkgmin'
            WHEN drugname_lower LIKE '%mcg/min%' AND drugname_lower NOT LIKE '%mcg/kg/min%' AND weight_kg IS NOT NULL THEN 'mcgmin_weight_converted'
            WHEN drugname_lower LIKE '%mcg/min%' AND drugname_lower NOT LIKE '%mcg/kg/min%' AND weight_kg IS NULL THEN 'mcgmin_missing_weight'
            WHEN drugname_lower LIKE '%units/min%' THEN 'units_min'
            WHEN drugname_lower LIKE '%units/hr%' THEN 'units_hr'
            WHEN drugname_lower LIKE '%ml/hr%' THEN 'ml_hr'
            ELSE 'unknown_unit'
        END AS vaso_dose_source_policy
    FROM classified
    WHERE drug_class IS NOT NULL
      AND (positive_rate OR stop_event)
),
ordered AS (
    SELECT
        *,
        LEAD(infusionoffset) OVER (PARTITION BY patientunitstayid, drug_class ORDER BY infusionoffset, source_ctid) AS next_offset
    FROM normalized
),
positive AS (
    SELECT
        patientunitstayid,
        drug_class,
        infusionoffset AS startoffset,
        LEAST(
            COALESCE(next_offset, infusionoffset + 240),
            infusionoffset + 240,
            (:max_hour + 1) * 60
        ) AS stopoffset_main,
        next_offset,
        drugrate_num,
        drugrate_text,
        vaso_dose_source_policy,
        weight_kg,
        CASE
            WHEN drug_class IN ('norepinephrine', 'epinephrine')
             AND (drugrate_num = 999 OR rate_mcgkgmin_raw = 999) THEN NULL
            ELSE rate_mcgkgmin_raw
        END AS rate_mcgkgmin,
        (drug_class IN ('norepinephrine', 'epinephrine') AND (drugrate_num = 999 OR rate_mcgkgmin_raw = 999)) AS vaso_999_sentinel_flag,
        (rate_mcgkgmin_raw IS NOT NULL AND rate_mcgkgmin_raw >= 10) AS vaso_extreme_dose_flag,
        (rate_mcgkgmin_raw IS NULL OR (drug_class IN ('norepinephrine', 'epinephrine') AND (drugrate_num = 999 OR rate_mcgkgmin_raw = 999))) AS vaso_dose_unknown_flag,
        (next_offset IS NULL) AS vaso_no_next_event_carried,
        (next_offset IS NULL OR next_offset > infusionoffset + 240) AS vaso_carry_capped_flag
    FROM ordered
    WHERE positive_rate
),
intervals AS (
    SELECT *
    FROM positive
    WHERE stopoffset_main - startoffset >= 60
)
SELECT *
FROM intervals;

CREATE INDEX ON tmp_sofa2_cv_vaso_intervals(patientunitstayid, startoffset, stopoffset_main);

CREATE TEMP TABLE tmp_sofa2_cv_vaso_hourly AS
SELECT
    g.patientunitstayid,
    g.hr,
    MAX(i.rate_mcgkgmin) FILTER (WHERE i.drug_class = 'norepinephrine') AS norepinephrine_max,
    MAX(i.rate_mcgkgmin) FILTER (WHERE i.drug_class = 'epinephrine') AS epinephrine_max,
    MAX(i.rate_mcgkgmin) FILTER (WHERE i.drug_class = 'dopamine') AS dopamine_max,
    COALESCE(BOOL_OR(i.drug_class = 'dobutamine'), FALSE) AS dobutamine_any,
    COALESCE(BOOL_OR(i.drug_class = 'vasopressin'), FALSE) AS vasopressin_any,
    COALESCE(BOOL_OR(i.drug_class = 'phenylephrine'), FALSE) AS phenylephrine_any,
    COALESCE(BOOL_OR(i.drug_class = 'milrinone'), FALSE) AS milrinone_any,
    COALESCE(BOOL_OR(i.drug_class IS NOT NULL), FALSE) AS any_vasoactive,
    COALESCE(BOOL_OR(i.drug_class IN ('dobutamine', 'dopamine', 'vasopressin', 'phenylephrine', 'milrinone')), FALSE) AS other_vasoactive_any,
    COALESCE(BOOL_OR(i.vaso_dose_unknown_flag), FALSE) AS vaso_dose_unknown_flag,
    COALESCE(BOOL_OR(i.vaso_dose_unknown_flag AND i.drug_class IN ('norepinephrine', 'epinephrine')), FALSE) AS ne_epi_dose_unknown_flag,
    COALESCE(BOOL_OR(i.vaso_999_sentinel_flag), FALSE) AS vaso_999_sentinel_flag,
    COALESCE(BOOL_OR(i.vaso_extreme_dose_flag), FALSE) AS vaso_extreme_dose_flag,
    COALESCE(BOOL_OR(i.vaso_carry_capped_flag), FALSE) AS vaso_carry_capped_flag,
    COALESCE(BOOL_OR(i.vaso_no_next_event_carried), FALSE) AS vaso_no_next_event_carried,
    STRING_AGG(DISTINCT i.drug_class, ',' ORDER BY i.drug_class)
        FILTER (WHERE i.drug_class IS NOT NULL) AS cv_vaso_drug_classes,
    STRING_AGG(DISTINCT i.vaso_dose_source_policy, ',' ORDER BY i.vaso_dose_source_policy)
        FILTER (WHERE i.vaso_dose_source_policy IS NOT NULL) AS cv_vaso_dose_source_policy,
    MAX(i.startoffset) AS cv_vaso_last_positive_offset,
    MAX(i.next_offset) AS cv_vaso_next_event_offset,
    MAX(i.stopoffset_main - i.startoffset) AS cv_vaso_carry_duration_min,
    'infusiondrug_event_240min_cap_duration_ge60_no_lookahead'::text AS cv_vaso_interval_method
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_cv_vaso_intervals i
 ON i.patientunitstayid = g.patientunitstayid
 AND i.startoffset < g.hour_endoffset
 AND i.stopoffset_main > g.hour_startoffset
 AND g.hour_endoffset >= i.startoffset + 60
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_cv_vaso_hourly(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_cv_mech_evidence AS
WITH treatment_evidence AS (
    SELECT
        t.patientunitstayid,
        t.treatmentoffset AS offset_min,
        'treatment'::text AS source,
        CASE
            WHEN lower(t.treatmentstring) LIKE '%intraaortic balloon pump%' OR lower(t.treatmentstring) LIKE '%iabp%' THEN 'IABP'
            WHEN lower(t.treatmentstring) LIKE '%impella%' THEN 'Impella'
            WHEN lower(t.treatmentstring) LIKE '%lvad%' OR lower(t.treatmentstring) LIKE '%rvad%' OR lower(t.treatmentstring) LIKE '%vad%' THEN 'VAD'
            ELSE 'other_mech'
        END AS mech_class,
        (lower(t.treatmentstring) LIKE '%removal%') AS is_removal,
        false AS cv_ecmo_type_unknown
    FROM :"source_schema".treatment t
    WHERE t.treatmentoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          lower(t.treatmentstring) LIKE '%intraaortic balloon pump%'
          OR lower(t.treatmentstring) LIKE '%iabp%'
          OR lower(t.treatmentstring) LIKE '%impella%'
          OR lower(t.treatmentstring) LIKE '%lvad%'
          OR lower(t.treatmentstring) LIKE '%rvad%'
          OR lower(t.treatmentstring) LIKE '%vad%'
      )
),
diagnosis_evidence AS (
    SELECT
        d.patientunitstayid,
        GREATEST(COALESCE(d.diagnosisoffset, 0), 0) AS offset_min,
        'diagnosis'::text AS source,
        CASE
            WHEN lower(d.diagnosisstring) LIKE '%intraaortic balloon pump%' OR lower(d.diagnosisstring) LIKE '%iabp%' THEN 'IABP'
            WHEN lower(d.diagnosisstring) LIKE '%impella%' THEN 'Impella'
            WHEN lower(d.diagnosisstring) LIKE '%lvad%' OR lower(d.diagnosisstring) LIKE '%rvad%' OR lower(d.diagnosisstring) LIKE '%vad%' THEN 'VAD'
            ELSE 'other_mech'
        END AS mech_class,
        false AS is_removal,
        false AS cv_ecmo_type_unknown
    FROM :"source_schema".diagnosis d
    WHERE COALESCE(d.diagnosisoffset, 0) BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          lower(d.diagnosisstring) LIKE '%intraaortic balloon pump%'
          OR lower(d.diagnosisstring) LIKE '%iabp%'
          OR lower(d.diagnosisstring) LIKE '%impella%'
          OR lower(d.diagnosisstring) LIKE '%lvad%'
          OR lower(d.diagnosisstring) LIKE '%rvad%'
          OR lower(d.diagnosisstring) LIKE '%vad%'
      )
),
nurse_evidence AS (
    SELECT
        n.patientunitstayid,
        n.nursingchartoffset AS offset_min,
        'nursecharting'::text AS source,
        CASE
            WHEN lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%ecmo%' THEN 'ECMO'
            WHEN lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%impella%' THEN 'Impella'
            WHEN lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%lvad%'
              OR lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%vad%' THEN 'VAD'
            ELSE 'other_mech'
        END AS mech_class,
        false AS is_removal,
        (lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%ecmo%') AS cv_ecmo_type_unknown
    FROM :"source_schema".nursecharting n
    WHERE n.nursingchartoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (
          lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%ecmo%'
          OR lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%impella%'
          OR lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%lvad%'
          OR lower(concat_ws('|', n.nursingchartcelltypecat, n.nursingchartcelltypevallabel, n.nursingchartcelltypevalname, n.nursingchartvalue)) LIKE '%vad%'
      )
),
pivoted_o2_ecmo AS (
    SELECT
        o.patientunitstayid,
        o.chartoffset AS offset_min,
        'pivoted_o2'::text AS source,
        'ECMO'::text AS mech_class,
        false AS is_removal,
        true AS cv_ecmo_type_unknown
    FROM :"source_schema".pivoted_o2 o
    WHERE o.chartoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND lower(o.o2_device) LIKE '%ecmo%'
)
SELECT * FROM treatment_evidence
UNION ALL SELECT * FROM diagnosis_evidence
UNION ALL SELECT * FROM nurse_evidence
UNION ALL SELECT * FROM pivoted_o2_ecmo;

CREATE INDEX ON tmp_sofa2_cv_mech_evidence(patientunitstayid, source, mech_class, offset_min);

CREATE TEMP TABLE tmp_sofa2_cv_mech_intervals AS
WITH grouped AS (
    SELECT
        patientunitstayid,
        source,
        mech_class,
        MIN(offset_min) AS startoffset,
        MAX(offset_min) AS lastoffset,
        MIN(offset_min) FILTER (WHERE is_removal) AS removal_offset,
        COUNT(*) AS n_events,
        BOOL_OR(is_removal) AS mech_support_removal_evidence,
        BOOL_OR(cv_ecmo_type_unknown) AS cv_ecmo_type_unknown
    FROM tmp_sofa2_cv_mech_evidence
    GROUP BY patientunitstayid, source, mech_class
)
SELECT
    patientunitstayid,
    source,
    mech_class,
    startoffset,
    CASE
        WHEN source = 'diagnosis' THEN LEAST(startoffset + 60, (:max_hour + 1) * 60)
        WHEN removal_offset IS NOT NULL AND removal_offset > startoffset THEN removal_offset
        WHEN n_events > 1 AND lastoffset > startoffset THEN lastoffset
        ELSE LEAST(startoffset + 60, (:max_hour + 1) * 60)
    END AS stopoffset,
    n_events,
    mech_support_removal_evidence,
    cv_ecmo_type_unknown,
    CASE
        WHEN source = 'diagnosis' THEN 'diagnosis_evidence_hour_only'
        WHEN removal_offset IS NOT NULL THEN 'first_to_removal'
        WHEN n_events > 1 THEN 'first_to_last_observed'
        ELSE 'single_evidence_hour'
    END AS cv_mech_support_interval_method,
    (source <> 'respiratorycare') AS cv_mech_support_timing_approx
FROM grouped;

CREATE INDEX ON tmp_sofa2_cv_mech_intervals(patientunitstayid, startoffset, stopoffset);

CREATE TEMP TABLE tmp_sofa2_cv_mech_hourly AS
SELECT
    g.patientunitstayid,
    g.hr,
    COALESCE(BOOL_OR(m.patientunitstayid IS NOT NULL), FALSE) AS cv_mech_support_any,
    COALESCE(BOOL_OR(m.mech_support_removal_evidence), FALSE) AS cv_mech_support_removal_evidence,
    COALESCE(BOOL_OR(m.cv_ecmo_type_unknown), FALSE) AS cv_ecmo_type_unknown,
    STRING_AGG(DISTINCT m.source, ',' ORDER BY m.source) FILTER (WHERE m.source IS NOT NULL) AS cv_mech_support_source,
    STRING_AGG(DISTINCT m.mech_class, ',' ORDER BY m.mech_class) FILTER (WHERE m.mech_class IS NOT NULL) AS cv_mech_support_class,
    STRING_AGG(DISTINCT m.cv_mech_support_interval_method, ',' ORDER BY m.cv_mech_support_interval_method) FILTER (WHERE m.cv_mech_support_interval_method IS NOT NULL) AS cv_mech_support_interval_method,
    COALESCE(BOOL_OR(m.cv_mech_support_timing_approx), FALSE) AS cv_mech_support_timing_approx
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_cv_mech_intervals m
  ON m.patientunitstayid = g.patientunitstayid
 AND m.startoffset < g.hour_endoffset
 AND m.stopoffset > g.hour_startoffset
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_cv_mech_hourly(patientunitstayid, hr);

CREATE TABLE :"target_schema".sofa2_stage_cv_raw AS
WITH joined AS (
    SELECT
        g.patientunitstayid,
        g.hr,
        g.hour_startoffset,
        g.hour_endoffset,
        m.map_min,
        m.map_source,
        (m.map_min IS NULL) AS cv_map_missing,
        v.norepinephrine_max,
        v.epinephrine_max,
        v.dopamine_max,
        v.dobutamine_any,
        v.vasopressin_any,
        v.phenylephrine_any,
        v.milrinone_any,
        v.any_vasoactive,
        v.other_vasoactive_any,
        v.vaso_dose_unknown_flag,
        v.ne_epi_dose_unknown_flag,
        v.vaso_999_sentinel_flag,
        v.vaso_extreme_dose_flag,
        v.vaso_carry_capped_flag,
        v.vaso_no_next_event_carried,
        v.cv_vaso_drug_classes,
        v.cv_vaso_dose_source_policy,
        v.cv_vaso_last_positive_offset,
        v.cv_vaso_next_event_offset,
        v.cv_vaso_carry_duration_min,
        v.cv_vaso_interval_method,
        mech.cv_mech_support_any,
        mech.cv_mech_support_removal_evidence,
        mech.cv_ecmo_type_unknown,
        mech.cv_mech_support_source,
        mech.cv_mech_support_class,
        mech.cv_mech_support_interval_method,
        mech.cv_mech_support_timing_approx
    FROM :"target_schema".sofa2_hourly_grid g
    LEFT JOIN tmp_sofa2_cv_map m USING (patientunitstayid, hr)
    LEFT JOIN tmp_sofa2_cv_vaso_hourly v USING (patientunitstayid, hr)
    LEFT JOIN tmp_sofa2_cv_mech_hourly mech USING (patientunitstayid, hr)
),
scored AS (
    SELECT
        *,
        COALESCE(norepinephrine_max, 0) + COALESCE(epinephrine_max, 0) AS ne_epi_sum,
        CASE
            WHEN COALESCE(dopamine_max, 0) > 40 THEN 4
            WHEN COALESCE(dopamine_max, 0) > 20 THEN 3
            WHEN COALESCE(dopamine_max, 0) > 0 THEN 2
            ELSE NULL
        END AS dopamine_score,
        CASE
            WHEN COALESCE(norepinephrine_max, 0) + COALESCE(epinephrine_max, 0) > 0.4 THEN 4
            WHEN (COALESCE(norepinephrine_max, 0) + COALESCE(epinephrine_max, 0) > 0.2)
              AND other_vasoactive_any THEN 4
            WHEN COALESCE(norepinephrine_max, 0) + COALESCE(epinephrine_max, 0) > 0.2 THEN 3
            WHEN (COALESCE(norepinephrine_max, 0) + COALESCE(epinephrine_max, 0) > 0)
              AND other_vasoactive_any THEN 3
            WHEN COALESCE(norepinephrine_max, 0) + COALESCE(epinephrine_max, 0) > 0 THEN 2
            ELSE NULL
        END AS ne_epi_score,
        CASE
            WHEN other_vasoactive_any THEN 2
            WHEN vaso_dose_unknown_flag THEN 2
            ELSE NULL
        END AS vaso_lower_bound_score,
        CASE
            WHEN COALESCE(map_min, 70) < 40 THEN 4
            WHEN COALESCE(map_min, 70) < 50 THEN 3
            WHEN COALESCE(map_min, 70) < 60 THEN 2
            WHEN COALESCE(map_min, 70) < 70 THEN 1
            ELSE 0
        END AS cv_map_fallback_score
    FROM joined
)
SELECT
    *,
    GREATEST(
        COALESCE(ne_epi_score, -1),
        COALESCE(dopamine_score, -1),
        COALESCE(vaso_lower_bound_score, -1)
    ) AS cv_vaso_score,
    CASE
        WHEN cv_mech_support_any THEN 4
        WHEN GREATEST(
            COALESCE(ne_epi_score, -1),
            COALESCE(dopamine_score, -1),
            COALESCE(vaso_lower_bound_score, -1)
        ) >= 0 THEN GREATEST(
            COALESCE(ne_epi_score, -1),
            COALESCE(dopamine_score, -1),
            COALESCE(vaso_lower_bound_score, -1)
        )
        ELSE cv_map_fallback_score
    END AS cardiovascular_hourly_default,
    CASE
        WHEN NOT cv_mech_support_any
         AND GREATEST(
            COALESCE(ne_epi_score, -1),
            COALESCE(dopamine_score, -1),
            COALESCE(vaso_lower_bound_score, -1)
         ) < 0 THEN true
        ELSE false
    END AS cv_map_fallback_used,
    (
        NOT cv_mech_support_any
        AND NOT any_vasoactive
        AND map_min IS NULL
    ) AS cv_no_cv_evidence
FROM scored;

ALTER TABLE :"target_schema".sofa2_stage_cv_raw
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_stage_cv_raw_patient_idx
    ON :"target_schema".sofa2_stage_cv_raw(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_stage_cv_raw IS
    'SOFA-2 cardiovascular hourly raw score inputs: mechanical support, vasoactive infusion intervals with 240min cap, and MAP fallback.';
