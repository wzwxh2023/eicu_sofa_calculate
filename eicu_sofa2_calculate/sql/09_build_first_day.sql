\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_first_day CASCADE;

CREATE TABLE :"target_schema".sofa2_first_day AS
WITH hourly_first_day AS (
    SELECT *
    FROM :"target_schema".sofa2_hourly
    WHERE hr BETWEEN 0 AND :max_hour
),
snapshot AS (
    SELECT *
    FROM (
        SELECT
            h.*,
            ROW_NUMBER() OVER (
                PARTITION BY h.patientunitstayid
                ORDER BY h.hr DESC
            ) AS rn
        FROM hourly_first_day h
    ) x
    WHERE rn = 1
),
brain_apache AS (
    SELECT
        patientunitstayid,
        CASE
            WHEN (day1eyes + day1verbal + day1motor) BETWEEN 3 AND 15
            THEN (day1eyes + day1verbal + day1motor)::smallint
            ELSE NULL::smallint
        END AS brain_apache_day1_gcs,
        CASE
            WHEN (day1eyes + day1verbal + day1motor) BETWEEN 13 AND 14 THEN 1
            WHEN (day1eyes + day1verbal + day1motor) BETWEEN 10 AND 12 THEN 2
            WHEN (day1eyes + day1verbal + day1motor) BETWEEN 6 AND 9 THEN 3
            WHEN (day1eyes + day1verbal + day1motor) BETWEEN 3 AND 5 THEN 4
            WHEN (day1eyes + day1verbal + day1motor) = 15 THEN 0
            ELSE NULL::integer
        END AS brain_apache_day1_score
    FROM :"source_schema".apachepredvar
),
organmax AS (
    SELECT
        h.patientunitstayid,
        MAX(h.unitdischargeoffset) AS unitdischargeoffset,
        MAX(h.hr) AS max_observed_hr,
        MIN(h.hour_startoffset) AS first_hour_startoffset,
        MAX(h.hour_endoffset) AS first_day_hour_endoffset,
        BOOL_OR(h.los_invalid_or_missing) AS los_invalid_or_missing,
        MAX(h.respiration_24hours_default) AS respiration_24hours_default,
        MAX(h.respiration_24hours_ecmo_any_sensitivity) AS respiration_24hours_ecmo_any_sensitivity,
        BOOL_OR(h.respiration_support_any_advanced) AS respiration_support_any_advanced,
        STRING_AGG(DISTINCT h.respiration_oxygenation_policy, ',' ORDER BY h.respiration_oxygenation_policy) AS respiration_oxygenation_policy,
        MAX(h.cardiovascular_24hours_default) AS cardiovascular_24hours_default,
        BOOL_OR(h.cv_mech_support_any) AS cv_mech_support_any,
        BOOL_OR(h.cv_any_vasoactive) AS cv_any_vasoactive,
        BOOL_OR(h.cv_map_fallback_used) AS cv_map_fallback_used,
        MAX(h.brain_24hours_default) AS brain_24hours_default_hourly_max,
        MAX(h.brain_24hours_nonprn_sensitivity) AS brain_24hours_nonprn_sensitivity_hourly_max,
        BOOL_OR(h.brain_is_sedated) AS brain_is_sedated,
        BOOL_OR(h.brain_delirium_med_on) AS brain_delirium_med_on,
        MAX(h.kidney_score) AS kidney_score,
        MAX(h.kidney_urine_fixed_clock_24hours_sensitivity_score) AS kidney_urine_fixed_clock_24hours_sensitivity_score,
        STRING_AGG(DISTINCT h.kidney_hourly_score_source, ',' ORDER BY h.kidney_hourly_score_source) AS kidney_hourly_score_source,
        BOOL_OR(h.kidney_rrt_source_apache) AS kidney_rrt_source_apache,
        BOOL_OR(h.kidney_rrt_source_treatment) AS kidney_rrt_source_treatment,
        BOOL_OR(h.kidney_rrt_source_dialysistotal) AS kidney_rrt_source_dialysistotal,
        MAX(h.hemostasis_24hours_lab48_rescue) AS hemostasis_24hours_lab48_rescue,
        MAX(h.liver_24hours_lab48_rescue) AS liver_24hours_lab48_rescue,
        STRING_AGG(DISTINCT h.platelet_source_policy, ',' ORDER BY h.platelet_source_policy) AS platelet_source_policy,
        STRING_AGG(DISTINCT h.bilirubin_source_policy, ',' ORDER BY h.bilirubin_source_policy) AS bilirubin_source_policy,
        BOOL_AND(h.respiration_missing_flag) AS respiration_missing_flag,
        BOOL_AND(h.cardiovascular_missing_flag) AS cardiovascular_missing_flag,
        BOOL_AND(h.hemostasis_missing_flag) AS hemostasis_missing_flag,
        BOOL_AND(h.liver_missing_flag) AS liver_missing_flag,
        BOOL_AND(h.brain_missing_flag) AS brain_missing_flag,
        BOOL_AND(h.kidney_missing_flag) AS kidney_missing_flag,
        BOOL_AND(h.kidney_missing_sensitivity_flag) AS kidney_missing_sensitivity_flag
    FROM hourly_first_day h
    GROUP BY h.patientunitstayid
),
finalised AS (
    SELECT
        o.*,
        ba.brain_apache_day1_gcs,
        ba.brain_apache_day1_score,
        COALESCE(o.brain_24hours_default_hourly_max, ba.brain_apache_day1_score) AS brain_24hours_default_first_day,
        COALESCE(o.brain_24hours_nonprn_sensitivity_hourly_max, ba.brain_apache_day1_score) AS brain_24hours_nonprn_sensitivity_first_day,
        (o.brain_24hours_default_hourly_max IS NULL AND ba.brain_apache_day1_score IS NOT NULL) AS brain_gcs_apache_day1_fallback_flag,
        (o.brain_24hours_nonprn_sensitivity_hourly_max IS NULL AND ba.brain_apache_day1_score IS NOT NULL) AS brain_apache_day1_fallback_applied_to_sensitivity_flag,
        (COALESCE(o.brain_24hours_default_hourly_max, ba.brain_apache_day1_score) IS NULL) AS brain_missing_after_apache_fallback_flag
    FROM organmax o
    LEFT JOIN brain_apache ba USING (patientunitstayid)
)
SELECT
    f.patientunitstayid,
    f.unitdischargeoffset,
    s.hr AS hr,
    f.first_hour_startoffset AS hour_startoffset,
    f.first_day_hour_endoffset AS hour_endoffset,
    f.los_invalid_or_missing,
    f.respiration_24hours_default,
    f.respiration_24hours_ecmo_any_sensitivity,
    f.respiration_support_any_advanced,
    f.respiration_oxygenation_policy,
    f.cardiovascular_24hours_default,
    f.cv_mech_support_any,
    f.cv_any_vasoactive,
    f.cv_map_fallback_used,
    f.brain_24hours_default_hourly_max AS brain_24hours_default,
    f.brain_24hours_nonprn_sensitivity_hourly_max AS brain_24hours_nonprn_sensitivity,
    f.brain_is_sedated,
    f.brain_delirium_med_on,
    f.kidney_score,
    f.kidney_urine_fixed_clock_24hours_sensitivity_score,
    f.kidney_hourly_score_source,
    f.kidney_rrt_source_apache,
    f.kidney_rrt_source_treatment,
    f.kidney_rrt_source_dialysistotal,
    f.hemostasis_24hours_lab48_rescue,
    f.liver_24hours_lab48_rescue,
    f.platelet_source_policy,
    f.bilirubin_source_policy,
    (
        COALESCE(f.respiration_24hours_default, 0)
      + COALESCE(f.cardiovascular_24hours_default, 0)
      + COALESCE(f.hemostasis_24hours_lab48_rescue, 0)
      + COALESCE(f.liver_24hours_lab48_rescue, 0)
      + COALESCE(f.brain_24hours_default_first_day, 0)
      + COALESCE(f.kidney_score, 0)
    )::integer AS sofa2_total_default,
    (
        COALESCE(f.respiration_24hours_ecmo_any_sensitivity, 0)
      + COALESCE(f.cardiovascular_24hours_default, 0)
      + COALESCE(f.hemostasis_24hours_lab48_rescue, 0)
      + COALESCE(f.liver_24hours_lab48_rescue, 0)
      + COALESCE(f.brain_24hours_nonprn_sensitivity_first_day, 0)
      + COALESCE(f.kidney_urine_fixed_clock_24hours_sensitivity_score, 0)
    )::integer AS sofa2_total_sensitivity_resp_brain_kidney_combined,
    f.respiration_missing_flag,
    f.cardiovascular_missing_flag,
    f.hemostasis_missing_flag,
    f.liver_missing_flag,
    f.brain_missing_flag,
    f.kidney_missing_flag,
    f.kidney_missing_sensitivity_flag,
    :'artifact_version'::text AS artifact_version,
    f.brain_apache_day1_gcs,
    f.brain_apache_day1_score,
    1::bigint AS rn,
    (f.max_observed_hr < :max_hour) AS first_day_window_incomplete,
    f.brain_gcs_apache_day1_fallback_flag,
    f.brain_apache_day1_fallback_applied_to_sensitivity_flag,
    f.brain_24hours_default_first_day,
    f.brain_24hours_nonprn_sensitivity_first_day,
    (
        COALESCE(f.respiration_24hours_default, 0)
      + COALESCE(f.cardiovascular_24hours_default, 0)
      + COALESCE(f.hemostasis_24hours_lab48_rescue, 0)
      + COALESCE(f.liver_24hours_lab48_rescue, 0)
      + COALESCE(f.brain_24hours_default_first_day, 0)
      + COALESCE(f.kidney_score, 0)
    )::integer AS sofa2_total_default_first_day,
    (
        COALESCE(f.respiration_24hours_ecmo_any_sensitivity, 0)
      + COALESCE(f.cardiovascular_24hours_default, 0)
      + COALESCE(f.hemostasis_24hours_lab48_rescue, 0)
      + COALESCE(f.liver_24hours_lab48_rescue, 0)
      + COALESCE(f.brain_24hours_nonprn_sensitivity_first_day, 0)
      + COALESCE(f.kidney_urine_fixed_clock_24hours_sensitivity_score, 0)
    )::integer AS sofa2_total_sensitivity_resp_brain_kidney_first_day,
    f.brain_missing_after_apache_fallback_flag,
    s.hr AS audit_snapshot_hr,
    s.sofa2_total_default AS sofa2_total_default_snapshot,
    (
        COALESCE(f.respiration_24hours_default, 0)
      + COALESCE(f.cardiovascular_24hours_default, 0)
      + COALESCE(f.hemostasis_24hours_lab48_rescue, 0)
      + COALESCE(f.liver_24hours_lab48_rescue, 0)
      + COALESCE(f.brain_24hours_default_first_day, 0)
      + COALESCE(f.kidney_score, 0)
      - COALESCE(s.sofa2_total_default, 0)
    )::integer AS snapshot_total_delta_organmax_minus_snapshot
FROM finalised f
JOIN snapshot s USING (patientunitstayid);

ALTER TABLE :"target_schema".sofa2_first_day
    ADD PRIMARY KEY (patientunitstayid);

CREATE INDEX sofa2_first_day_snapshot_hr_idx
    ON :"target_schema".sofa2_first_day(audit_snapshot_hr);

COMMENT ON TABLE :"target_schema".sofa2_first_day IS
    'SOFA-2 first-day organ-max artifact: total is SUM(max first-day organ scores). hr=max_hour/latest snapshot is retained only as audit_snapshot_hr and snapshot total delta columns.';
