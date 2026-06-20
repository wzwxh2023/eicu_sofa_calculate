\ir 00_config.sql

-- Derive first-day SOFA-1 from hourly scores.
-- Primary first-day scores use each organ's maximum score across observed first-day hours.
-- The hr=23/latest row is retained only as an explicitly named snapshot audit.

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
), first_day_agg AS (
    SELECT
        patientunitstayid,
        MAX(respiration_24hours) AS respiration_first_day,
        MAX(coagulation_24hours_strict24) AS coagulation_first_day_strict24,
        MAX(coagulation_24hours_lab48_rescue) AS coagulation_first_day_lab48_rescue,
        MAX(coagulation_24hours_full48_exploratory) AS coagulation_first_day_full48_exploratory,
        MAX(liver_24hours_strict24) AS liver_first_day_strict24,
        MAX(liver_24hours_lab48_rescue) AS liver_first_day_lab48_rescue,
        MAX(liver_24hours_full48_exploratory) AS liver_first_day_full48_exploratory,
        MAX(cardiovascular_24hours) AS cardiovascular_first_day,
        MAX(cns_24hours) AS cns_first_day_hourly,
        MAX(renal_24hours) AS renal_first_day,
        MAX(coagulation_lab48_rescue_candidate) AS coagulation_lab48_rescue_candidate_first_day,
        MAX(liver_lab48_rescue_candidate) AS liver_lab48_rescue_candidate_first_day,
        BOOL_OR(COALESCE(platelet_strict24_has_evidence, false)) AS platelet_strict24_has_evidence_first_day,
        BOOL_OR(COALESCE(bilirubin_strict24_has_evidence, false)) AS bilirubin_strict24_has_evidence_first_day,
        BOOL_OR(COALESCE(platelet_lab48_rescue_used, false)) AS platelet_lab48_rescue_used_first_day,
        BOOL_OR(COALESCE(bilirubin_lab48_rescue_used, false)) AS bilirubin_lab48_rescue_used_first_day,
        MAX(platelet_age_hours_lab48_rescue) FILTER (WHERE platelet_lab48_rescue_used) AS platelet_age_hours_lab48_rescue_first_day,
        MAX(bilirubin_age_hours_lab48_rescue) FILTER (WHERE bilirubin_lab48_rescue_used) AS bilirubin_age_hours_lab48_rescue_first_day,
        BOOL_OR(COALESCE(platelet_from_preicu_lab48_rescue, false) AND COALESCE(platelet_lab48_rescue_used, false)) AS platelet_from_preicu_lab48_rescue_first_day,
        BOOL_OR(COALESCE(bilirubin_from_preicu_lab48_rescue, false) AND COALESCE(bilirubin_lab48_rescue_used, false)) AS bilirubin_from_preicu_lab48_rescue_first_day
    FROM :"target_schema".sofa1_hourly
    WHERE hr BETWEEN 0 AND 23
    GROUP BY patientunitstayid
), finalised AS (
    SELECT
        s.*,
        a.respiration_first_day,
        a.coagulation_first_day_strict24,
        a.coagulation_first_day_lab48_rescue,
        a.coagulation_first_day_full48_exploratory,
        a.liver_first_day_strict24,
        a.liver_first_day_lab48_rescue,
        a.liver_first_day_full48_exploratory,
        a.cardiovascular_first_day,
        a.cns_first_day_hourly,
        a.renal_first_day,
        a.coagulation_lab48_rescue_candidate_first_day,
        a.liver_lab48_rescue_candidate_first_day,
        a.platelet_strict24_has_evidence_first_day,
        a.bilirubin_strict24_has_evidence_first_day,
        a.platelet_lab48_rescue_used_first_day,
        a.bilirubin_lab48_rescue_used_first_day,
        a.platelet_age_hours_lab48_rescue_first_day,
        a.bilirubin_age_hours_lab48_rescue_first_day,
        a.platelet_from_preicu_lab48_rescue_first_day,
        a.bilirubin_from_preicu_lab48_rescue_first_day,
        (a.cns_first_day_hourly IS NULL AND s.cns_apache_score IS NOT NULL) AS cns_daylevel_fallback_used_first_day,
        CASE WHEN a.cns_first_day_hourly IS NULL THEN s.cns_apache_score ELSE a.cns_first_day_hourly END AS cns_first_day_with_fallback,
        CASE WHEN s.cns_24hours IS NULL THEN s.cns_apache_score ELSE s.cns_24hours END AS cns_snapshot_with_fallback,
        (
            COALESCE(s.respiration_24hours, 0)
            + COALESCE(s.coagulation_24hours_strict24, 0)
            + COALESCE(s.liver_24hours_strict24, 0)
            + COALESCE(s.cardiovascular_24hours, 0)
            + COALESCE(CASE WHEN s.cns_24hours IS NULL THEN s.cns_apache_score ELSE s.cns_24hours END, 0)
            + COALESCE(s.renal_24hours, 0)
        )::int AS sofa1_snapshot_total_strict24,
        (
            COALESCE(s.respiration_24hours, 0)
            + COALESCE(s.coagulation_24hours_lab48_rescue, 0)
            + COALESCE(s.liver_24hours_lab48_rescue, 0)
            + COALESCE(s.cardiovascular_24hours, 0)
            + COALESCE(CASE WHEN s.cns_24hours IS NULL THEN s.cns_apache_score ELSE s.cns_24hours END, 0)
            + COALESCE(s.renal_24hours, 0)
        )::int AS sofa1_snapshot_total_lab48_rescue,
        (
            COALESCE(s.respiration_24hours, 0)
            + COALESCE(s.coagulation_24hours_full48_exploratory, 0)
            + COALESCE(s.liver_24hours_full48_exploratory, 0)
            + COALESCE(s.cardiovascular_24hours, 0)
            + COALESCE(CASE WHEN s.cns_24hours IS NULL THEN s.cns_apache_score ELSE s.cns_24hours END, 0)
            + COALESCE(s.renal_24hours, 0)
        )::int AS sofa1_snapshot_total_full48_exploratory
    FROM snap s
    JOIN first_day_agg a USING (patientunitstayid)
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
    respiration_first_day AS respiration_24hours,
    cardiovascular_first_day AS cardiovascular_24hours,
    cns_first_day_hourly AS cns_24hours,
    renal_first_day AS renal_24hours,
    coagulation_first_day_strict24 AS coagulation_24hours_strict24,
    liver_first_day_strict24 AS liver_24hours_strict24,
    coagulation_first_day_full48_exploratory AS coagulation_24hours_full48_exploratory,
    liver_first_day_full48_exploratory AS liver_24hours_full48_exploratory,
    platelet_strict24_has_evidence_first_day AS platelet_strict24_has_evidence,
    bilirubin_strict24_has_evidence_first_day AS bilirubin_strict24_has_evidence,
    coagulation_lab48_rescue_candidate_first_day AS coagulation_lab48_rescue_candidate,
    liver_lab48_rescue_candidate_first_day AS liver_lab48_rescue_candidate,
    platelet_lab48_rescue_used_first_day AS platelet_lab48_rescue_used,
    bilirubin_lab48_rescue_used_first_day AS bilirubin_lab48_rescue_used,
    coagulation_first_day_lab48_rescue AS coagulation_24hours_lab48_rescue,
    liver_first_day_lab48_rescue AS liver_24hours_lab48_rescue,
    CASE
        WHEN platelet_strict24_has_evidence_first_day AND platelet_lab48_rescue_used_first_day THEN 'mixed_first_day'
        WHEN platelet_strict24_has_evidence_first_day THEN 'strict24'
        WHEN platelet_lab48_rescue_used_first_day THEN 'lab48_rescue'
        ELSE 'missing_to_zero'
    END AS platelet_source_policy,
    CASE
        WHEN bilirubin_strict24_has_evidence_first_day AND bilirubin_lab48_rescue_used_first_day THEN 'mixed_first_day'
        WHEN bilirubin_strict24_has_evidence_first_day THEN 'strict24'
        WHEN bilirubin_lab48_rescue_used_first_day THEN 'lab48_rescue'
        ELSE 'missing_to_zero'
    END AS bilirubin_source_policy,
    platelet_age_hours_lab48_rescue_first_day AS platelet_age_hours_lab48_rescue,
    bilirubin_age_hours_lab48_rescue_first_day AS bilirubin_age_hours_lab48_rescue,
    platelet_from_preicu_lab48_rescue_first_day AS platelet_from_preicu_lab48_rescue,
    bilirubin_from_preicu_lab48_rescue_first_day AS bilirubin_from_preicu_lab48_rescue,
    (
        COALESCE(respiration_first_day, 0)
        + COALESCE(coagulation_first_day_strict24, 0)
        + COALESCE(liver_first_day_strict24, 0)
        + COALESCE(cardiovascular_first_day, 0)
        + COALESCE(cns_first_day_with_fallback, 0)
        + COALESCE(renal_first_day, 0)
    )::int AS sofa1_total_strict24,
    (
        COALESCE(respiration_first_day, 0)
        + COALESCE(coagulation_first_day_lab48_rescue, 0)
        + COALESCE(liver_first_day_lab48_rescue, 0)
        + COALESCE(cardiovascular_first_day, 0)
        + COALESCE(cns_first_day_with_fallback, 0)
        + COALESCE(renal_first_day, 0)
    )::int AS sofa1_total_lab48_rescue,
    (
        COALESCE(respiration_first_day, 0)
        + COALESCE(coagulation_first_day_full48_exploratory, 0)
        + COALESCE(liver_first_day_full48_exploratory, 0)
        + COALESCE(cardiovascular_first_day, 0)
        + COALESCE(cns_first_day_with_fallback, 0)
        + COALESCE(renal_first_day, 0)
    )::int AS sofa1_total_full48_exploratory,
    (
        COALESCE(respiration_first_day, 0)
        + COALESCE(coagulation_first_day_lab48_rescue, 0)
        + COALESCE(liver_first_day_lab48_rescue, 0)
        + COALESCE(cardiovascular_first_day, 0)
        + COALESCE(cns_first_day_with_fallback, 0)
        + COALESCE(renal_first_day, 0)
    )::int > (
        COALESCE(respiration_first_day, 0)
        + COALESCE(coagulation_first_day_strict24, 0)
        + COALESCE(liver_first_day_strict24, 0)
        + COALESCE(cardiovascular_first_day, 0)
        + COALESCE(cns_first_day_with_fallback, 0)
        + COALESCE(renal_first_day, 0)
    )::int AS sofa1_lab48_rescue_changed_total,
    sofa1_snapshot_total_strict24,
    sofa1_snapshot_total_lab48_rescue,
    sofa1_snapshot_total_full48_exploratory,
    target,
    snapshot_hr,
    first_day_window_incomplete,
    minutes_observed_in_window,
    hour_bins_observed_in_window,
    cns_daylevel_fallback_used_first_day AS cns_daylevel_fallback_used,
    cns_first_day_with_fallback,
    cns_first_day_with_fallback AS cns_24hours_snapshot
FROM finalised
ORDER BY patientunitstayid;

CREATE UNIQUE INDEX ON :"target_schema".sofa1_first_day(patientunitstayid);
