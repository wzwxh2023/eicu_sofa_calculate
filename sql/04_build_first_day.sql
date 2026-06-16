\ir 00_config.sql

-- Derive first-day SOFA-1 snapshot from hourly scores.
-- Rule: prefer hr=23; if the first-day window is incomplete, use the latest available hour.

DROP TABLE IF EXISTS :"target_schema".sofa1_first_day CASCADE;

CREATE TABLE :"target_schema".sofa1_first_day AS
WITH ranked AS (
    SELECT
        h.*,
        (h.hr = 23) AS target,
        ROW_NUMBER() OVER (
            PARTITION BY h.patientunitstayid
            ORDER BY (h.hr = 23) DESC, h.hr DESC
        ) AS rn
    FROM :"target_schema".sofa1_hourly h
), snap AS (
    SELECT
        *,
        hr AS snapshot_hr,
        (hr < 23) AS first_day_window_incomplete,
        LEAST(GREATEST(COALESCE(unitdischargeoffset, 0), 0), 1440) AS minutes_observed_in_window,
        hr + 1 AS hour_bins_observed_in_window,
        CASE
            WHEN gcs_apache IS NULL THEN NULL
            WHEN gcs_apache < 6 THEN 4
            WHEN gcs_apache BETWEEN 6 AND 9 THEN 3
            WHEN gcs_apache BETWEEN 10 AND 12 THEN 2
            WHEN gcs_apache BETWEEN 13 AND 14 THEN 1
            ELSE 0
        END AS cns_apache_score
    FROM ranked
    WHERE rn = 1
), finalised AS (
    SELECT
        *,
        (cns_24hours IS NULL AND cns_apache_score IS NOT NULL) AS cns_daylevel_fallback_used,
        CASE WHEN cns_24hours IS NULL THEN cns_apache_score ELSE cns_24hours END AS cns_24hours_snapshot
    FROM snap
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
    platelet_source_policy,
    bilirubin_source_policy,
    platelet_age_hours_lab48_rescue,
    bilirubin_age_hours_lab48_rescue,
    platelet_from_preicu_lab48_rescue,
    bilirubin_from_preicu_lab48_rescue,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_strict24, 0)
        + COALESCE(liver_24hours_strict24, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours_snapshot, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_total_strict24,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_lab48_rescue, 0)
        + COALESCE(liver_24hours_lab48_rescue, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours_snapshot, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_total_lab48_rescue,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_full48_exploratory, 0)
        + COALESCE(liver_24hours_full48_exploratory, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours_snapshot, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_total_full48_exploratory,
    (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_lab48_rescue, 0)
        + COALESCE(liver_24hours_lab48_rescue, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours_snapshot, 0)
        + COALESCE(renal_24hours, 0)
    )::int > (
        COALESCE(respiration_24hours, 0)
        + COALESCE(coagulation_24hours_strict24, 0)
        + COALESCE(liver_24hours_strict24, 0)
        + COALESCE(cardiovascular_24hours, 0)
        + COALESCE(cns_24hours_snapshot, 0)
        + COALESCE(renal_24hours, 0)
    )::int AS sofa1_lab48_rescue_changed_total,
    target,
    snapshot_hr,
    first_day_window_incomplete,
    minutes_observed_in_window,
    hour_bins_observed_in_window,
    cns_daylevel_fallback_used,
    cns_24hours_snapshot
FROM finalised
ORDER BY patientunitstayid;

CREATE UNIQUE INDEX ON :"target_schema".sofa1_first_day(patientunitstayid);
