\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_hourly_lab_components CASCADE;

CREATE TABLE :"target_schema".sofa2_hourly_lab_components AS
WITH rolled AS (
    SELECT
        r.*,
        MAX(r.hemostasis_hourly_strict24) OVER w AS hemostasis_24hours_strict24,
        MAX(r.liver_hourly_strict24) OVER w AS liver_24hours_strict24,
        MAX(r.hemostasis_hourly_full48_exploratory) OVER w AS hemostasis_24hours_full48_exploratory,
        MAX(r.liver_hourly_full48_exploratory) OVER w AS liver_24hours_full48_exploratory,
        (MAX((r.platelet_strict_observed)::int) OVER w) = 1 AS platelet_strict24_has_evidence,
        (MAX((r.bilirubin_strict_observed)::int) OVER w) = 1 AS bilirubin_strict24_has_evidence
    FROM :"target_schema".sofa2_stage_platelet_liver_raw r
    WINDOW w AS (
        PARTITION BY r.patientunitstayid
        ORDER BY r.hr
        ROWS BETWEEN 23 PRECEDING AND CURRENT ROW
    )
),
selected AS (
    SELECT
        *,
        ((NOT platelet_strict24_has_evidence) AND hemostasis_hourly_full48_exploratory IS NOT NULL) AS platelet_lab48_rescue_used,
        ((NOT bilirubin_strict24_has_evidence) AND liver_hourly_full48_exploratory IS NOT NULL) AS bilirubin_lab48_rescue_used,
        CASE
            WHEN platelet_strict24_has_evidence THEN hemostasis_24hours_strict24
            ELSE hemostasis_hourly_full48_exploratory
        END AS hemostasis_24hours_lab48_rescue,
        CASE
            WHEN bilirubin_strict24_has_evidence THEN liver_24hours_strict24
            ELSE liver_hourly_full48_exploratory
        END AS liver_24hours_lab48_rescue
    FROM rolled
)
SELECT
    patientunitstayid,
    hr,
    hour_startoffset,
    hour_endoffset,
    platelet_min_strict24,
    platelet_offset_strict24,
    platelet_min_lab48_rescue,
    platelet_offset_lab48_rescue,
    bilirubin_max_strict24,
    bilirubin_offset_strict24,
    bilirubin_value_source_strict24,
    bilirubin_max_lab48_rescue,
    bilirubin_offset_lab48_rescue,
    bilirubin_value_source_lab48_rescue,
    hemostasis_hourly_strict24,
    hemostasis_hourly_full48_exploratory,
    liver_hourly_strict24,
    liver_hourly_full48_exploratory,
    platelet_strict_observed,
    bilirubin_strict_observed,
    hemostasis_24hours_strict24,
    liver_24hours_strict24,
    hemostasis_24hours_full48_exploratory,
    liver_24hours_full48_exploratory,
    platelet_strict24_has_evidence,
    bilirubin_strict24_has_evidence,
    hemostasis_hourly_full48_exploratory AS hemostasis_lab48_rescue_candidate,
    liver_hourly_full48_exploratory AS liver_lab48_rescue_candidate,
    platelet_lab48_rescue_used,
    bilirubin_lab48_rescue_used,
    hemostasis_24hours_lab48_rescue,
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
    (hour_endoffset - platelet_offset_lab48_rescue) / 60.0 AS platelet_age_hours_lab48_rescue,
    (hour_endoffset - bilirubin_offset_lab48_rescue) / 60.0 AS bilirubin_age_hours_lab48_rescue,
    COALESCE(platelet_offset_lab48_rescue < 0, FALSE) AS platelet_from_preicu_lab48_rescue,
    COALESCE(bilirubin_offset_lab48_rescue < 0, FALSE) AS bilirubin_from_preicu_lab48_rescue,
    platelet_zero_flag,
    bilirubin_zero_flag,
    bilirubin_censored_text_flag,
    bilirubin_text_lt_flag,
    bilirubin_text_gt_flag,
    platelet_high_outlier_excluded,
    platelet_outside_valid_range_count,
    bilirubin_high_extreme_flag,
    bilirubin_unparsed_text_count
FROM selected;

ALTER TABLE :"target_schema".sofa2_hourly_lab_components
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_hourly_lab_components_patient_idx
    ON :"target_schema".sofa2_hourly_lab_components(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_hourly_lab_components IS
    'SOFA-2 hemostasis/liver hourly scores. Stage 05 computes current-hour strict evidence and current-hour 48h rescue candidates; this assembly applies the single 24h rolling strict window. Lab48 rescue uses the current-hour 48h candidate only when the rolling strict24 window has no lab evidence.';

DROP TABLE IF EXISTS :"target_schema".sofa2_hourly_resp_components CASCADE;

CREATE TABLE :"target_schema".sofa2_hourly_resp_components AS
WITH raw AS (
    SELECT
        o.patientunitstayid,
        o.hr,
        o.hour_startoffset,
        o.hour_endoffset,
        s.support_vent_interval,
        s.support_intubated,
        s.support_tracheostomy,
        s.support_niv_cpap,
        s.support_hfnc,
        s.support_long_term_home_ventilation,
        s.support_any_advanced,
        s.source_respiratorycare_airway,
        s.source_respiratorycare_vent_interval,
        s.source_careplan,
        s.source_treatment,
        s.source_respchart_device,
        s.source_pivoted_o2_device,
        s.ecmo_any_evidence,
        s.ecmo_respiratory_override,
        s.ecmo_any_as_resp4_sensitivity,
        s.support_source_policy,
        s.support_time_resolution,
        o.pao2,
        o.pao2_offset,
        o.pao2_source,
        o.fio2,
        o.fio2_offset,
        o.fio2_source,
        o.raw_spo2,
        o.spo2_offset,
        o.spo2_source,
        o.pf_1h_latest,
        o.pf_1h_gap_min,
        o.sf_1h_latest,
        o.sf_1h_gap_min,
        o.pf_same_offset,
        o.pf_same_offset_offset,
        o.sf_eligible_spo2_lt98,
        o.sf_fallback_after_pf_missing,
        o.pf_rescue_120m,
        o.pf_rescue_gap_min,
        o.oxygenation_policy,
        CASE
            WHEN s.ecmo_respiratory_override THEN 4
            WHEN o.pf_1h_latest IS NOT NULL THEN
                CASE
                    WHEN o.pf_1h_latest <= 75 AND s.support_any_advanced THEN 4
                    WHEN o.pf_1h_latest <= 150 AND s.support_any_advanced THEN 3
                    WHEN o.pf_1h_latest <= 225 THEN 2
                    WHEN o.pf_1h_latest <= 300 THEN 1
                    ELSE 0
                END
            WHEN o.sf_1h_latest IS NOT NULL AND o.raw_spo2 < 98 THEN
                CASE
                    WHEN o.sf_1h_latest <= 120 AND s.support_any_advanced THEN 4
                    WHEN o.sf_1h_latest <= 200 AND s.support_any_advanced THEN 3
                    WHEN o.sf_1h_latest <= 250 THEN 2
                    WHEN o.sf_1h_latest <= 300 THEN 1
                    ELSE 0
                END
            ELSE 0
        END AS respiration_hourly_default,
        CASE
            WHEN s.ecmo_any_as_resp4_sensitivity THEN 4
            WHEN o.pf_1h_latest IS NOT NULL THEN
                CASE
                    WHEN o.pf_1h_latest <= 75 AND s.support_any_advanced THEN 4
                    WHEN o.pf_1h_latest <= 150 AND s.support_any_advanced THEN 3
                    WHEN o.pf_1h_latest <= 225 THEN 2
                    WHEN o.pf_1h_latest <= 300 THEN 1
                    ELSE 0
                END
            WHEN o.sf_1h_latest IS NOT NULL AND o.raw_spo2 < 98 THEN
                CASE
                    WHEN o.sf_1h_latest <= 120 AND s.support_any_advanced THEN 4
                    WHEN o.sf_1h_latest <= 200 AND s.support_any_advanced THEN 3
                    WHEN o.sf_1h_latest <= 250 THEN 2
                    WHEN o.sf_1h_latest <= 300 THEN 1
                    ELSE 0
                END
            ELSE 0
        END AS respiration_hourly_ecmo_any_sensitivity
    FROM :"target_schema".sofa2_stage_resp_oxygenation o
    JOIN :"target_schema".sofa2_stage_resp_support s USING (patientunitstayid, hr)
),
rolled AS (
    SELECT
        raw.*,
        MAX(respiration_hourly_default) OVER w AS respiration_24hours_default,
        MAX(respiration_hourly_ecmo_any_sensitivity) OVER w AS respiration_24hours_ecmo_any_sensitivity
    FROM raw
    WINDOW w AS (
        PARTITION BY raw.patientunitstayid
        ORDER BY raw.hr
        ROWS BETWEEN 23 PRECEDING AND CURRENT ROW
    )
)
SELECT *
FROM rolled;

ALTER TABLE :"target_schema".sofa2_hourly_resp_components
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_hourly_resp_components_patient_idx
    ON :"target_schema".sofa2_hourly_resp_components(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_hourly_resp_components IS
    'SOFA-2 respiratory hourly raw and rolling scores using default mimic_like_1h_pf_sf oxygenation and advanced support gate.';

DROP TABLE IF EXISTS :"target_schema".sofa2_hourly_cv_components CASCADE;

CREATE TABLE :"target_schema".sofa2_hourly_cv_components AS
SELECT
    c.*,
    MAX(c.cardiovascular_hourly_default) OVER w AS cardiovascular_24hours_default
FROM :"target_schema".sofa2_stage_cv_raw c
WINDOW w AS (
    PARTITION BY c.patientunitstayid
    ORDER BY c.hr
    ROWS BETWEEN 23 PRECEDING AND CURRENT ROW
);

ALTER TABLE :"target_schema".sofa2_hourly_cv_components
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_hourly_cv_components_patient_idx
    ON :"target_schema".sofa2_hourly_cv_components(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_hourly_cv_components IS
    'SOFA-2 cardiovascular hourly raw and rolling scores using mechanical support, vasoactive infusion, and MAP fallback.';

DROP TABLE IF EXISTS :"target_schema".sofa2_hourly_brain_components CASCADE;

CREATE TABLE :"target_schema".sofa2_hourly_brain_components AS
SELECT
    b.*,
    MAX(b.brain_final_raw_hourly_score) OVER w AS brain_24hours_default,
    MAX(b.brain_final_raw_hourly_nonprn_sensitivity) OVER w AS brain_24hours_nonprn_sensitivity
FROM :"target_schema".sofa2_stage_brain_raw b
WINDOW w AS (
    PARTITION BY b.patientunitstayid
    ORDER BY b.hr
    ROWS BETWEEN 23 PRECEDING AND CURRENT ROW
);

ALTER TABLE :"target_schema".sofa2_hourly_brain_components
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_hourly_brain_components_patient_idx
    ON :"target_schema".sofa2_hourly_brain_components(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_hourly_brain_components IS
    'SOFA-2 brain/CNS hourly raw and rolling scores using sedative-aware GCS LOCF and delirium medication lift.';

DROP TABLE IF EXISTS :"target_schema".sofa2_hourly_kidney_components CASCADE;

CREATE TABLE :"target_schema".sofa2_hourly_kidney_components AS
SELECT
    k.*,
    MAX(k.kidney_hourly_raw) OVER w AS kidney_score,
    MAX(k.kidney_urine_fixed_clock_sensitivity_score) OVER w AS kidney_urine_fixed_clock_24hours_sensitivity_score
FROM :"target_schema".sofa2_stage_kidney_raw k
WINDOW w AS (
    PARTITION BY k.patientunitstayid
    ORDER BY k.hr
    ROWS BETWEEN 23 PRECEDING AND CURRENT ROW
);

ALTER TABLE :"target_schema".sofa2_hourly_kidney_components
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_hourly_kidney_components_patient_idx
    ON :"target_schema".sofa2_hourly_kidney_components(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_hourly_kidney_components IS
    'SOFA-2 kidney hourly raw and rolling scores using creatinine, RRT, virtual RRT metabolic criterion, and event-anchored rolling urine-output-rate.';

DROP TABLE IF EXISTS :"target_schema".sofa2_hourly CASCADE;

CREATE TABLE :"target_schema".sofa2_hourly AS
SELECT
    g.patientunitstayid,
    g.unitdischargeoffset,
    g.hr,
    g.hour_startoffset,
    g.hour_endoffset,
    g.los_invalid_or_missing,
    r.respiration_24hours_default,
    r.respiration_24hours_ecmo_any_sensitivity,
    r.support_any_advanced AS respiration_support_any_advanced,
    r.oxygenation_policy AS respiration_oxygenation_policy,
    c.cardiovascular_24hours_default,
    c.cv_mech_support_any,
    c.any_vasoactive AS cv_any_vasoactive,
    c.cv_map_fallback_used,
    b.brain_24hours_default,
    b.brain_24hours_nonprn_sensitivity,
    b.brain_is_sedated,
    b.brain_delirium_med_on,
    k.kidney_score,
    k.kidney_urine_fixed_clock_24hours_sensitivity_score,
    k.kidney_hourly_score_source,
    k.kidney_rrt_source_apache,
    k.kidney_rrt_source_treatment,
    k.kidney_rrt_source_dialysistotal,
    l.hemostasis_24hours_lab48_rescue,
    l.liver_24hours_lab48_rescue,
    l.platelet_source_policy,
    l.bilirubin_source_policy,
    (
        COALESCE(r.respiration_24hours_default, 0)
      + COALESCE(c.cardiovascular_24hours_default, 0)
      + COALESCE(l.hemostasis_24hours_lab48_rescue, 0)
      + COALESCE(l.liver_24hours_lab48_rescue, 0)
      + COALESCE(b.brain_24hours_default, 0)
      + COALESCE(k.kidney_score, 0)
    )::integer AS sofa2_total_default,
    (
        COALESCE(r.respiration_24hours_ecmo_any_sensitivity, 0)
      + COALESCE(c.cardiovascular_24hours_default, 0)
      + COALESCE(l.hemostasis_24hours_lab48_rescue, 0)
      + COALESCE(l.liver_24hours_lab48_rescue, 0)
      + COALESCE(b.brain_24hours_nonprn_sensitivity, 0)
      + COALESCE(k.kidney_urine_fixed_clock_24hours_sensitivity_score, 0)
    )::integer AS sofa2_total_sensitivity_resp_brain_kidney_combined,
    (
        r.pf_1h_latest IS NULL
        AND r.sf_1h_latest IS NULL
        AND NOT COALESCE(r.ecmo_respiratory_override, FALSE)
    ) AS respiration_missing_flag,
    COALESCE(c.cv_no_cv_evidence, FALSE) AS cardiovascular_missing_flag,
    (NOT COALESCE(l.platelet_strict24_has_evidence, FALSE) AND NOT COALESCE(l.platelet_lab48_rescue_used, FALSE)) AS hemostasis_missing_flag,
    (NOT COALESCE(l.bilirubin_strict24_has_evidence, FALSE) AND NOT COALESCE(l.bilirubin_lab48_rescue_used, FALSE)) AS liver_missing_flag,
    (b.brain_final_raw_hourly_score IS NULL) AS brain_missing_flag,
    (k.kidney_hourly_raw IS NULL) AS kidney_missing_flag,
    (k.kidney_urine_fixed_clock_24hours_sensitivity_score IS NULL) AS kidney_missing_sensitivity_flag,
    :'artifact_version'::text AS artifact_version
FROM :"target_schema".sofa2_hourly_grid g
JOIN :"target_schema".sofa2_hourly_resp_components r USING (patientunitstayid, hr)
JOIN :"target_schema".sofa2_hourly_cv_components c USING (patientunitstayid, hr)
JOIN :"target_schema".sofa2_hourly_brain_components b USING (patientunitstayid, hr)
JOIN :"target_schema".sofa2_hourly_kidney_components k USING (patientunitstayid, hr)
JOIN :"target_schema".sofa2_hourly_lab_components l USING (patientunitstayid, hr);

ALTER TABLE :"target_schema".sofa2_hourly
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_hourly_patient_idx
    ON :"target_schema".sofa2_hourly(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_hourly IS
    'SOFA-2 hourly artifact assembled from organ-specific rolling component scores. Total columns are policy-named; no naked sofa2_total column is emitted.';
