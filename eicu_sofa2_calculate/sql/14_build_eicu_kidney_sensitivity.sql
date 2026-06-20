\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_kidney_sensitivity_hourly CASCADE;
DROP TABLE IF EXISTS :"target_schema".sofa2_kidney_sensitivity_first_day CASCADE;

CREATE TABLE :"target_schema".sofa2_kidney_sensitivity_hourly AS
WITH scored AS (
    SELECT
        h.patientunitstayid,
        h.hr,
        h.hour_startoffset,
        h.hour_endoffset,
        h.sofa2_total_default,
        h.kidney_score AS kidney_score_default_24hours,
        k.kidney_hourly_raw AS kidney_hourly_raw_default,
        k.kidney_creatinine_raw,
        k.kidney_rrt_on,
        k.kidney_virtual_rrt_metabolic_criterion,
        k.kidney_urine_score_main_eicu_observed_duration_22_30h,
        k.kidney_urine_fixed_clock_sensitivity_score,
        k.kidney_urine_fixed_clock_24hours_sensitivity_score,
        k.kidney_rate_6h,
        k.kidney_rate_12h,
        k.kidney_rate_24h,
        k.kidney_uo_cnt_fixed_6h,
        k.kidney_uo_cnt_fixed_12h,
        k.kidney_uo_cnt_fixed_24h,
        k.kidney_uo_rate_6_12,
        k.kidney_uo_rate_ge12_30,
        k.kidney_uo_rate_22_30,
        k.kidney_uo_obs_h_6_12,
        k.kidney_uo_obs_h_ge12_30,
        k.kidney_uo_obs_h_22_30,
        k.kidney_uo_max_gap_min,
        k.kidney_uo_n_events,
        k.kidney_weight_used,
        CASE
            WHEN h.hr >= 5 AND k.kidney_rate_6h < 0.5 THEN 1
            WHEN h.hr >= 5 AND k.kidney_rate_6h IS NOT NULL THEN 0
            ELSE NULL
        END AS kidney_urine_fixed_clock_6h_guarded_score,
        CASE
            WHEN h.hr >= 11 AND k.kidney_rate_12h = 0 AND k.kidney_uo_cnt_fixed_12h >= 2 THEN 3
            WHEN h.hr >= 11 AND k.kidney_rate_12h < 0.5 THEN 2
            WHEN h.hr >= 11 AND k.kidney_rate_12h IS NOT NULL THEN 0
            ELSE NULL
        END AS kidney_urine_fixed_clock_12h_guarded_score,
        CASE
            WHEN h.hr >= 23 AND k.kidney_rate_24h < 0.3 THEN 3
            WHEN h.hr >= 23 AND k.kidney_rate_24h IS NOT NULL THEN 0
            ELSE NULL
        END AS kidney_urine_strict_fixed_24h_score,
        NULLIF(GREATEST(
            COALESCE(CASE
                WHEN h.hr >= 5 AND k.kidney_rate_6h < 0.5 THEN 1
                WHEN h.hr >= 5 AND k.kidney_rate_6h IS NOT NULL THEN 0
                ELSE NULL
            END, -1),
            COALESCE(CASE
                WHEN h.hr >= 11 AND k.kidney_rate_12h = 0 AND k.kidney_uo_cnt_fixed_12h >= 2 THEN 3
                WHEN h.hr >= 11 AND k.kidney_rate_12h < 0.5 THEN 2
                WHEN h.hr >= 11 AND k.kidney_rate_12h IS NOT NULL THEN 0
                ELSE NULL
            END, -1),
            COALESCE(CASE
                WHEN h.hr >= 23 AND k.kidney_rate_24h < 0.3 THEN 3
                WHEN h.hr >= 23 AND k.kidney_rate_24h IS NOT NULL THEN 0
                ELSE NULL
            END, -1)
        ), -1) AS kidney_urine_fixed_clock_full_window_guarded_score,
        CASE
            WHEN COALESCE(k.kidney_rrt_on, FALSE) THEN 4
            WHEN COALESCE(k.kidney_virtual_rrt_metabolic_criterion, FALSE) THEN 4
            ELSE NULLIF(GREATEST(
                COALESCE(k.kidney_creatinine_raw, -1),
                COALESCE(NULLIF(GREATEST(
                    COALESCE(CASE
                        WHEN h.hr >= 5 AND k.kidney_rate_6h < 0.5 THEN 1
                        WHEN h.hr >= 5 AND k.kidney_rate_6h IS NOT NULL THEN 0
                        ELSE NULL
                    END, -1),
                    COALESCE(CASE
                        WHEN h.hr >= 11 AND k.kidney_rate_12h = 0 AND k.kidney_uo_cnt_fixed_12h >= 2 THEN 3
                        WHEN h.hr >= 11 AND k.kidney_rate_12h < 0.5 THEN 2
                        WHEN h.hr >= 11 AND k.kidney_rate_12h IS NOT NULL THEN 0
                        ELSE NULL
                    END, -1),
                    COALESCE(CASE
                        WHEN h.hr >= 23 AND k.kidney_rate_24h < 0.3 THEN 3
                        WHEN h.hr >= 23 AND k.kidney_rate_24h IS NOT NULL THEN 0
                        ELSE NULL
                    END, -1)
                ), -1), -1)
            ), -1)
        END AS kidney_hourly_raw_fixed_clock_full,
        CASE
            WHEN COALESCE(k.kidney_rrt_on, FALSE) THEN 4
            WHEN COALESCE(k.kidney_virtual_rrt_metabolic_criterion, FALSE) THEN 4
            ELSE NULLIF(GREATEST(
                COALESCE(k.kidney_creatinine_raw, -1),
                COALESCE(
                    CASE
                        WHEN h.hr >= 23 AND k.kidney_rate_24h < 0.3 THEN 3
                        WHEN h.hr >= 23 AND k.kidney_rate_24h IS NOT NULL THEN 0
                        ELSE NULL
                    END,
                    -1
                )
            ), -1)
        END AS kidney_hourly_raw_strict_fixed_24h
    FROM :"target_schema".sofa2_hourly h
    JOIN :"target_schema".sofa2_hourly_kidney_components k USING (patientunitstayid, hr)
),
rolled AS (
    SELECT
        *,
        MAX(kidney_hourly_raw_fixed_clock_full) OVER w AS kidney_score_fixed_clock_full_24hours,
        MAX(kidney_hourly_raw_strict_fixed_24h) OVER w AS kidney_score_strict_fixed_24h_24hours
    FROM scored
    WINDOW w AS (
        PARTITION BY patientunitstayid
        ORDER BY hr
        ROWS BETWEEN 23 PRECEDING AND CURRENT ROW
    )
)
SELECT
    patientunitstayid,
    hr,
    hour_startoffset,
    hour_endoffset,
    kidney_score_default_24hours,
    kidney_score_fixed_clock_full_24hours,
    kidney_score_strict_fixed_24h_24hours,
    kidney_hourly_raw_default,
    kidney_hourly_raw_fixed_clock_full,
    kidney_hourly_raw_strict_fixed_24h,
    kidney_creatinine_raw,
    kidney_rrt_on,
    kidney_virtual_rrt_metabolic_criterion,
    kidney_urine_score_main_eicu_observed_duration_22_30h,
    kidney_urine_fixed_clock_sensitivity_score,
    kidney_urine_fixed_clock_24hours_sensitivity_score,
    kidney_urine_fixed_clock_6h_guarded_score,
    kidney_urine_fixed_clock_12h_guarded_score,
    kidney_urine_fixed_clock_full_window_guarded_score,
    kidney_urine_strict_fixed_24h_score,
    kidney_rate_6h,
    kidney_rate_12h,
    kidney_rate_24h,
    kidney_uo_cnt_fixed_6h,
    kidney_uo_cnt_fixed_12h,
    kidney_uo_cnt_fixed_24h,
    kidney_uo_rate_6_12,
    kidney_uo_rate_ge12_30,
    kidney_uo_rate_22_30,
    kidney_uo_obs_h_6_12,
    kidney_uo_obs_h_ge12_30,
    kidney_uo_obs_h_22_30,
    kidney_uo_max_gap_min,
    kidney_uo_n_events,
    kidney_weight_used,
    (kidney_urine_fixed_clock_full_window_guarded_score IS NOT NULL) AS kidney_fixed_clock_has_urine_evidence,
    (kidney_urine_strict_fixed_24h_score IS NOT NULL) AS kidney_strict_fixed_24h_has_urine_evidence,
    sofa2_total_default,
    sofa2_total_default
      - COALESCE(kidney_score_default_24hours, 0)
      + COALESCE(kidney_score_fixed_clock_full_24hours, 0) AS sofa2_total_kidney_fixed_clock_full,
    sofa2_total_default
      - COALESCE(kidney_score_default_24hours, 0)
      + COALESCE(kidney_score_strict_fixed_24h_24hours, 0) AS sofa2_total_kidney_strict_fixed_24h,
    COALESCE(kidney_score_fixed_clock_full_24hours, 0)
      - COALESCE(kidney_score_default_24hours, 0) AS kidney_delta_fixed_clock_full_minus_default,
    COALESCE(kidney_score_strict_fixed_24h_24hours, 0)
      - COALESCE(kidney_score_default_24hours, 0) AS kidney_delta_strict_fixed_24h_minus_default,
    :'artifact_version'::text AS artifact_version
FROM rolled;

ALTER TABLE :"target_schema".sofa2_kidney_sensitivity_hourly
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_kidney_sensitivity_hourly_patient_idx
    ON :"target_schema".sofa2_kidney_sensitivity_hourly(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_kidney_sensitivity_hourly IS
    'eICU SOFA-2 kidney-only sensitivity artifact: default event-anchored rolling urine-output-rate kidney score, fixed-clock 6/12/24h urine comparator, and strict fixed 24h urine comparator.';

CREATE TABLE :"target_schema".sofa2_kidney_sensitivity_first_day AS
WITH kidney_first_day AS (
    SELECT
        patientunitstayid,
        MAX(kidney_score_default_24hours) AS kidney_score_default_24hours,
        MAX(kidney_score_fixed_clock_full_24hours) AS kidney_score_fixed_clock_full_24hours,
        MAX(kidney_score_strict_fixed_24h_24hours) AS kidney_score_strict_fixed_24h_24hours,
        MAX(kidney_urine_score_main_eicu_observed_duration_22_30h) AS kidney_urine_score_main_eicu_observed_duration_22_30h,
        MAX(kidney_urine_fixed_clock_sensitivity_score) AS kidney_urine_fixed_clock_sensitivity_score,
        MAX(kidney_urine_fixed_clock_24hours_sensitivity_score) AS kidney_urine_fixed_clock_24hours_sensitivity_score,
        MAX(kidney_urine_fixed_clock_6h_guarded_score) AS kidney_urine_fixed_clock_6h_guarded_score,
        MAX(kidney_urine_fixed_clock_12h_guarded_score) AS kidney_urine_fixed_clock_12h_guarded_score,
        MAX(kidney_urine_fixed_clock_full_window_guarded_score) AS kidney_urine_fixed_clock_full_window_guarded_score,
        MAX(kidney_urine_strict_fixed_24h_score) AS kidney_urine_strict_fixed_24h_score,
        MIN(kidney_rate_6h) FILTER (WHERE kidney_rate_6h IS NOT NULL) AS kidney_rate_6h,
        MIN(kidney_rate_12h) FILTER (WHERE kidney_rate_12h IS NOT NULL) AS kidney_rate_12h,
        MIN(kidney_rate_24h) FILTER (WHERE kidney_rate_24h IS NOT NULL) AS kidney_rate_24h,
        MAX(kidney_uo_cnt_fixed_6h) AS kidney_uo_cnt_fixed_6h,
        MAX(kidney_uo_cnt_fixed_12h) AS kidney_uo_cnt_fixed_12h,
        MAX(kidney_uo_cnt_fixed_24h) AS kidney_uo_cnt_fixed_24h,
        MAX(kidney_uo_obs_h_6_12) AS kidney_uo_obs_h_6_12,
        MAX(kidney_uo_obs_h_ge12_30) AS kidney_uo_obs_h_ge12_30,
        MAX(kidney_uo_obs_h_22_30) AS kidney_uo_obs_h_22_30,
        MAX(kidney_uo_max_gap_min) AS kidney_uo_max_gap_min,
        MAX(kidney_uo_n_events) AS kidney_uo_n_events,
        BOOL_OR(kidney_fixed_clock_has_urine_evidence) AS kidney_fixed_clock_has_urine_evidence,
        BOOL_OR(kidney_strict_fixed_24h_has_urine_evidence) AS kidney_strict_fixed_24h_has_urine_evidence
    FROM :"target_schema".sofa2_kidney_sensitivity_hourly
    WHERE hr BETWEEN 0 AND :max_hour
    GROUP BY patientunitstayid
),
non_kidney AS (
    SELECT
        patientunitstayid,
        (
            COALESCE(respiration_24hours_default, 0)
          + COALESCE(cardiovascular_24hours_default, 0)
          + COALESCE(hemostasis_24hours_lab48_rescue, 0)
          + COALESCE(liver_24hours_lab48_rescue, 0)
          + COALESCE(brain_24hours_default_first_day, 0)
        )::integer AS non_kidney_default_organmax_sum
    FROM :"target_schema".sofa2_first_day
)
SELECT
    fd.patientunitstayid,
    fd.audit_snapshot_hr AS hr,
    fd.hour_startoffset,
    fd.hour_endoffset,
    fd.first_day_window_incomplete,
    k.kidney_score_default_24hours,
    k.kidney_score_fixed_clock_full_24hours,
    k.kidney_score_strict_fixed_24h_24hours,
    k.kidney_urine_score_main_eicu_observed_duration_22_30h,
    k.kidney_urine_fixed_clock_sensitivity_score,
    k.kidney_urine_fixed_clock_24hours_sensitivity_score,
    k.kidney_urine_fixed_clock_6h_guarded_score,
    k.kidney_urine_fixed_clock_12h_guarded_score,
    k.kidney_urine_fixed_clock_full_window_guarded_score,
    k.kidney_urine_strict_fixed_24h_score,
    k.kidney_rate_6h,
    k.kidney_rate_12h,
    k.kidney_rate_24h,
    k.kidney_uo_cnt_fixed_6h,
    k.kidney_uo_cnt_fixed_12h,
    k.kidney_uo_cnt_fixed_24h,
    k.kidney_uo_obs_h_6_12,
    k.kidney_uo_obs_h_ge12_30,
    k.kidney_uo_obs_h_22_30,
    k.kidney_uo_max_gap_min,
    k.kidney_uo_n_events,
    k.kidney_fixed_clock_has_urine_evidence,
    k.kidney_strict_fixed_24h_has_urine_evidence,
    fd.sofa2_total_default_first_day,
    nk.non_kidney_default_organmax_sum + COALESCE(k.kidney_score_fixed_clock_full_24hours, 0) AS sofa2_total_first_day_kidney_fixed_clock_full,
    nk.non_kidney_default_organmax_sum + COALESCE(k.kidney_score_strict_fixed_24h_24hours, 0) AS sofa2_total_first_day_kidney_strict_fixed_24h,
    COALESCE(k.kidney_score_fixed_clock_full_24hours, 0) - COALESCE(k.kidney_score_default_24hours, 0) AS kidney_delta_fixed_clock_full_minus_default,
    COALESCE(k.kidney_score_strict_fixed_24h_24hours, 0) - COALESCE(k.kidney_score_default_24hours, 0) AS kidney_delta_strict_fixed_24h_minus_default,
    :'artifact_version'::text AS artifact_version
FROM :"target_schema".sofa2_first_day fd
JOIN kidney_first_day k USING (patientunitstayid)
JOIN non_kidney nk USING (patientunitstayid);

ALTER TABLE :"target_schema".sofa2_kidney_sensitivity_first_day
    ADD PRIMARY KEY (patientunitstayid);

CREATE INDEX sofa2_kidney_sensitivity_first_day_hr_idx
    ON :"target_schema".sofa2_kidney_sensitivity_first_day(hr);

COMMENT ON TABLE :"target_schema".sofa2_kidney_sensitivity_first_day IS
    'First-day organ-max artifact for eICU SOFA-2 kidney-only sensitivity variants. Sensitivity totals use corrected non-kidney first-day organ maxima plus first-day sensitivity kidney maxima; they do not inherit snapshot totals.';
