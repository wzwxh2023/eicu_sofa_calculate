\ir 00_config.sql

-- Score hourly SOFA-1 tri-version outputs from source-derived hourly inputs.
-- Column order intentionally mirrors `output/v2/eicu/data/sofa1_hourly_recomputed.csv`.

DROP TABLE IF EXISTS :"target_schema".sofa1_hourly CASCADE;
DROP TABLE IF EXISTS tmp_eicu_sofa1_hourly_urine_selected;

CREATE TEMP TABLE tmp_eicu_sofa1_hourly_urine_selected AS
WITH available AS (
    SELECT
        patientunitstayid,
        hr,
        chartoffset,
        uo_24hr,
        uo_24hr_available,
        uo_tm_24hr,
        uo_n_events_24hr,
        uo_max_gap_24hr_min,
        uo_score_uncertain,
        CASE
            WHEN ROUND(uo_24hr::numeric, 10) < 200 THEN 4
            WHEN ROUND(uo_24hr::numeric, 10) < 500 THEN 3
            ELSE 0
        END AS urine_score
    FROM :"target_schema".urine_output_rate
    WHERE hr BETWEEN 0 AND :max_hour
      AND uo_24hr_available
), ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY patientunitstayid, hr
            ORDER BY urine_score DESC, chartoffset ASC
        ) AS rn
    FROM available
)
SELECT
    patientunitstayid,
    hr,
    uo_24hr,
    uo_24hr_available,
    uo_tm_24hr,
    uo_n_events_24hr,
    uo_max_gap_24hr_min,
    uo_score_uncertain,
    urine_score
FROM ranked
WHERE rn = 1;
CREATE UNIQUE INDEX ON tmp_eicu_sofa1_hourly_urine_selected(patientunitstayid, hr);

CREATE TABLE :"target_schema".sofa1_hourly AS
WITH scored AS (
    SELECT
        i.patientunitstayid,
        i.unitdischargeoffset,
        i.hr,
        i.startoffset,
        i.endoffset,
        i.first_day_window_complete,
        i.pf_primary,
        i.pf_rescue_120m,
        i.pf_rescue_gap_min,
        i.strict_invasive_support,
        i.support_respiratorycare_airway,
        i.support_careplan_intubated,
        i.support_apache_intubated,
        i.gcs_primary,
        i.gcs_primary_offset,
        i.gcs_apache,
        i.platelet_min_strict24,
        i.platelet_offset_strict24,
        i.platelet_min_lab48_candidate,
        i.platelet_offset_lab48_candidate,
        i.bilirubin_max_strict24,
        i.bilirubin_offset_strict24,
        i.bilirubin_max_lab48_candidate,
        i.bilirubin_offset_lab48_candidate,
        i.creatinine_max,
        i.creatinine_offset,
        i.map_min,
        i.dopamine_max,
        i.epinephrine_max,
        i.norepinephrine_max,
        i.dobutamine_any,
        i.any_sofa_vaso,
        i.vaso_unscored_unit_any,
        i.vaso_dose_unknown_any,
        i.dopamine_dose_unknown_any,
        i.epinephrine_dose_unknown_any,
        i.norepinephrine_dose_unknown_any,
        i.platelet_lab48_lower_boundary_count,
        i.bilirubin_lab48_lower_boundary_count,
        u.uo_24hr,
        u.uo_24hr_available AS uo_24hr_available,
        u.uo_tm_24hr,
        u.uo_n_events_24hr,
        u.uo_max_gap_24hr_min,
        u.uo_score_uncertain AS uo_score_uncertain,
        u.urine_score,
        CASE
            WHEN COALESCE(i.pf_primary, i.pf_rescue_120m) IS NULL THEN 0
            WHEN i.strict_invasive_support AND COALESCE(i.pf_primary, i.pf_rescue_120m) < 100 THEN 4
            WHEN i.strict_invasive_support AND COALESCE(i.pf_primary, i.pf_rescue_120m) < 200 THEN 3
            WHEN COALESCE(i.pf_primary, i.pf_rescue_120m) < 300 THEN 2
            WHEN COALESCE(i.pf_primary, i.pf_rescue_120m) < 400 THEN 1
            ELSE 0
        END AS respiration_hourly,
        (COALESCE(i.pf_primary, i.pf_rescue_120m) IS NOT NULL) AS respiration_available,
        (i.strict_invasive_support AND COALESCE(i.pf_primary, i.pf_rescue_120m) IS NULL) AS resp_support_pf_missing,
        CASE
            WHEN COALESCE(i.dopamine_max, -1) > 15
              OR COALESCE(i.epinephrine_max, -1) > 0.1
              OR COALESCE(i.norepinephrine_max, -1) > 0.1 THEN 4
            WHEN (i.dopamine_max IS NOT NULL AND i.dopamine_max > 5)
              OR (i.epinephrine_max IS NOT NULL AND i.epinephrine_max > 0 AND i.epinephrine_max <= 0.1)
              OR (i.norepinephrine_max IS NOT NULL AND i.norepinephrine_max > 0 AND i.norepinephrine_max <= 0.1)
              OR i.epinephrine_dose_unknown_any
              OR i.norepinephrine_dose_unknown_any THEN 3
            WHEN (i.dopamine_max IS NOT NULL AND i.dopamine_max > 0 AND i.dopamine_max <= 5)
              OR i.dobutamine_any
              OR i.dopamine_dose_unknown_any THEN 2
            WHEN i.map_min IS NOT NULL AND i.map_min < 70 THEN 1
            WHEN i.dopamine_max IS NOT NULL
              OR i.epinephrine_max IS NOT NULL
              OR i.norepinephrine_max IS NOT NULL
              OR i.map_min IS NOT NULL
              OR i.dobutamine_any THEN 0
            ELSE NULL
        END AS cardiovascular_hourly,
        CASE
            WHEN i.gcs_primary IS NULL THEN NULL
            WHEN i.gcs_primary < 6 THEN 4
            WHEN i.gcs_primary BETWEEN 6 AND 9 THEN 3
            WHEN i.gcs_primary BETWEEN 10 AND 12 THEN 2
            WHEN i.gcs_primary BETWEEN 13 AND 14 THEN 1
            ELSE 0
        END AS cns_hourly,
        CASE
            WHEN i.creatinine_max IS NULL AND u.urine_score IS NULL THEN NULL
            ELSE GREATEST(
                COALESCE(CASE
                    WHEN i.creatinine_max >= 5 THEN 4
                    WHEN i.creatinine_max >= 3.5 THEN 3
                    WHEN i.creatinine_max >= 2 THEN 2
                    WHEN i.creatinine_max >= 1.2 THEN 1
                    WHEN i.creatinine_max IS NOT NULL THEN 0
                    ELSE NULL
                END, -1),
                COALESCE(u.urine_score, -1)
            )
        END AS renal_hourly,
        CASE
            WHEN i.platelet_min_strict24 IS NULL THEN NULL
            WHEN i.platelet_min_strict24 < 20 THEN 4
            WHEN i.platelet_min_strict24 < 50 THEN 3
            WHEN i.platelet_min_strict24 < 100 THEN 2
            WHEN i.platelet_min_strict24 < 150 THEN 1
            ELSE 0
        END AS coagulation_hourly_strict24,
        CASE
            WHEN i.platelet_min_lab48_candidate IS NULL THEN NULL
            WHEN i.platelet_min_lab48_candidate < 20 THEN 4
            WHEN i.platelet_min_lab48_candidate < 50 THEN 3
            WHEN i.platelet_min_lab48_candidate < 100 THEN 2
            WHEN i.platelet_min_lab48_candidate < 150 THEN 1
            ELSE 0
        END AS coagulation_hourly_full48,
        CASE
            WHEN i.bilirubin_max_strict24 IS NULL THEN NULL
            WHEN i.bilirubin_max_strict24 >= 12 THEN 4
            WHEN i.bilirubin_max_strict24 >= 6 THEN 3
            WHEN i.bilirubin_max_strict24 >= 2 THEN 2
            WHEN i.bilirubin_max_strict24 >= 1.2 THEN 1
            ELSE 0
        END AS liver_hourly_strict24,
        CASE
            WHEN i.bilirubin_max_lab48_candidate IS NULL THEN NULL
            WHEN i.bilirubin_max_lab48_candidate >= 12 THEN 4
            WHEN i.bilirubin_max_lab48_candidate >= 6 THEN 3
            WHEN i.bilirubin_max_lab48_candidate >= 2 THEN 2
            WHEN i.bilirubin_max_lab48_candidate >= 1.2 THEN 1
            ELSE 0
        END AS liver_hourly_full48,
        (i.platelet_min_strict24 IS NOT NULL) AS platelet_strict_observed,
        (i.bilirubin_max_strict24 IS NOT NULL) AS bilirubin_strict_observed
    FROM :"target_schema".sofa1_hourly_inputs i
    LEFT JOIN tmp_eicu_sofa1_hourly_urine_selected u USING (patientunitstayid, hr)
), rolled AS (
    SELECT
        scored.*,
        MAX(respiration_hourly) OVER w AS respiration_24hours,
        MAX(cardiovascular_hourly) OVER w AS cardiovascular_24hours,
        MAX(cns_hourly) OVER w AS cns_24hours,
        MAX(renal_hourly) OVER w AS renal_24hours,
        MAX(coagulation_hourly_strict24) OVER w AS coagulation_24hours_strict24,
        MAX(liver_hourly_strict24) OVER w AS liver_24hours_strict24,
        MAX(coagulation_hourly_full48) OVER w AS coagulation_24hours_full48_exploratory,
        MAX(liver_hourly_full48) OVER w AS liver_24hours_full48_exploratory,
        BOOL_OR(platelet_strict_observed) OVER w AS platelet_strict24_has_evidence,
        BOOL_OR(bilirubin_strict_observed) OVER w AS bilirubin_strict24_has_evidence
    FROM scored
    WINDOW w AS (
        PARTITION BY patientunitstayid
        ORDER BY hr
        ROWS BETWEEN 23 PRECEDING AND CURRENT ROW
    )
), rescue AS (
    SELECT
        rolled.*,
        coagulation_hourly_full48 AS coagulation_lab48_rescue_candidate,
        liver_hourly_full48 AS liver_lab48_rescue_candidate,
        ((NOT platelet_strict24_has_evidence) AND coagulation_hourly_full48 IS NOT NULL) AS platelet_lab48_rescue_used,
        ((NOT bilirubin_strict24_has_evidence) AND liver_hourly_full48 IS NOT NULL) AS bilirubin_lab48_rescue_used,
        CASE
            WHEN platelet_strict24_has_evidence THEN coagulation_24hours_strict24
            ELSE coagulation_hourly_full48
        END AS coagulation_24hours_lab48_rescue,
        CASE
            WHEN bilirubin_strict24_has_evidence THEN liver_24hours_strict24
            ELSE liver_hourly_full48
        END AS liver_24hours_lab48_rescue
    FROM rolled
)
SELECT
    patientunitstayid,
    unitdischargeoffset,
    hr,
    startoffset,
    endoffset,
    first_day_window_complete,
    pf_primary,
    pf_rescue_120m,
    pf_rescue_gap_min,
    strict_invasive_support,
    support_respiratorycare_airway,
    support_careplan_intubated,
    support_apache_intubated,
    gcs_primary,
    gcs_primary_offset,
    gcs_apache,
    platelet_min_strict24,
    platelet_offset_strict24,
    platelet_min_lab48_candidate,
    platelet_offset_lab48_candidate,
    bilirubin_max_strict24,
    bilirubin_offset_strict24,
    bilirubin_max_lab48_candidate,
    bilirubin_offset_lab48_candidate,
    creatinine_max,
    creatinine_offset,
    map_min,
    dopamine_max,
    epinephrine_max,
    norepinephrine_max,
    dobutamine_any,
    any_sofa_vaso,
    vaso_unscored_unit_any,
    vaso_dose_unknown_any,
    dopamine_dose_unknown_any,
    epinephrine_dose_unknown_any,
    norepinephrine_dose_unknown_any,
    platelet_lab48_lower_boundary_count,
    bilirubin_lab48_lower_boundary_count,
    uo_24hr,
    uo_24hr_available,
    uo_tm_24hr,
    uo_n_events_24hr,
    uo_max_gap_24hr_min,
    uo_score_uncertain,
    urine_score,
    respiration_hourly,
    respiration_available,
    resp_support_pf_missing,
    cardiovascular_hourly,
    cns_hourly,
    renal_hourly,
    coagulation_hourly_strict24,
    coagulation_hourly_full48,
    liver_hourly_strict24,
    liver_hourly_full48,
    platelet_strict_observed,
    bilirubin_strict_observed,
    respiration_24hours,
    cardiovascular_24hours,
    cns_24hours,
    renal_24hours,
    coagulation_24hours_strict24,
    liver_24hours_strict24,
    coagulation_24hours_full48_exploratory,
    liver_24hours_full48_exploratory,
    platelet_strict24_has_evidence,
    bilirubin_strict24_has_evidence,
    coagulation_lab48_rescue_candidate,
    liver_lab48_rescue_candidate,
    platelet_lab48_rescue_used,
    bilirubin_lab48_rescue_used,
    coagulation_24hours_lab48_rescue,
    liver_24hours_lab48_rescue,
    CASE
        WHEN platelet_strict24_has_evidence THEN 'strict24'
        WHEN platelet_lab48_rescue_used THEN 'lab48_rescue'
        ELSE 'missing_to_zero'
    END AS platelet_source_policy,
    CASE
        WHEN bilirubin_strict24_has_evidence THEN 'strict24'
        WHEN bilirubin_lab48_rescue_used THEN 'lab48_rescue'
        ELSE 'missing_to_zero'
    END AS bilirubin_source_policy,
    (endoffset - platelet_offset_lab48_candidate) / 60.0 AS platelet_age_hours_lab48_rescue,
    (endoffset - bilirubin_offset_lab48_candidate) / 60.0 AS bilirubin_age_hours_lab48_rescue,
    COALESCE(platelet_offset_lab48_candidate < 0, FALSE) AS platelet_from_preicu_lab48_rescue,
    COALESCE(bilirubin_offset_lab48_candidate < 0, FALSE) AS bilirubin_from_preicu_lab48_rescue,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_strict24, 0)
        + COALESCE(liver_24hours_strict24, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_total_strict24,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_lab48_rescue, 0)
        + COALESCE(liver_24hours_lab48_rescue, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_total_lab48_rescue,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_full48_exploratory, 0)
        + COALESCE(liver_24hours_full48_exploratory, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_total_full48_exploratory,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_lab48_rescue, 0)
        + COALESCE(liver_24hours_lab48_rescue, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours, 0)
        + COALESCE(renal_24hours, 0)
    )::int > (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_strict24, 0)
        + COALESCE(liver_24hours_strict24, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_lab48_rescue_changed_total
FROM rescue
ORDER BY patientunitstayid, hr;

CREATE UNIQUE INDEX ON :"target_schema".sofa1_hourly(patientunitstayid, hr);
CREATE INDEX ON :"target_schema".sofa1_hourly(patientunitstayid);
