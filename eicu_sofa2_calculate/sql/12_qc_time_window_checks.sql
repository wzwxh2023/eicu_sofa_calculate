\ir 00_config.sql

SELECT :"target_schema".assert_latest_eicu_sofa2(:'artifact_version');

SELECT 'final_hourly_rows' AS metric, count(*)::text AS value
FROM :"target_schema".sofa2_hourly
UNION ALL
SELECT 'final_hourly_stays', count(DISTINCT patientunitstayid)::text
FROM :"target_schema".sofa2_hourly
UNION ALL
SELECT 'final_hourly_vs_grid_row_match', (
    (SELECT count(*) FROM :"target_schema".sofa2_hourly)
    =
    (SELECT count(*) FROM :"target_schema".sofa2_hourly_grid)
)::text
UNION ALL
SELECT 'final_hourly_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_hourly
UNION ALL
SELECT 'final_first_day_rows', count(*)::text
FROM :"target_schema".sofa2_first_day
UNION ALL
SELECT 'final_first_day_unique_key', (count(*) = count(DISTINCT patientunitstayid))::text
FROM :"target_schema".sofa2_first_day
UNION ALL
SELECT 'final_first_day_latest_hour_less_than_max_hour', count(*)::text
FROM :"target_schema".sofa2_first_day
WHERE hr < :max_hour
UNION ALL
SELECT 'first_day_window_incomplete_flag_count', count(*)::text
FROM :"target_schema".sofa2_first_day
WHERE first_day_window_incomplete
UNION ALL
SELECT 'final_total_default_out_of_range', count(*)::text
FROM :"target_schema".sofa2_hourly
WHERE sofa2_total_default NOT BETWEEN 0 AND 24
UNION ALL
SELECT 'final_total_sensitivity_resp_brain_kidney_out_of_range', count(*)::text
FROM :"target_schema".sofa2_hourly
WHERE sofa2_total_sensitivity_resp_brain_kidney_combined NOT BETWEEN 0 AND 24
UNION ALL
SELECT 'final_first_day_total_default_out_of_range', count(*)::text
FROM :"target_schema".sofa2_first_day
WHERE sofa2_total_default_first_day NOT BETWEEN 0 AND 24
UNION ALL
SELECT 'final_first_day_total_sensitivity_resp_brain_kidney_out_of_range', count(*)::text
FROM :"target_schema".sofa2_first_day
WHERE sofa2_total_sensitivity_resp_brain_kidney_first_day NOT BETWEEN 0 AND 24
UNION ALL
SELECT 'naked_sofa2_total_column_count', count(*)::text
FROM information_schema.columns
WHERE table_schema = :'target_schema'
  AND table_name IN ('sofa2_hourly', 'sofa2_first_day')
  AND column_name = 'sofa2_total'
UNION ALL
SELECT 'brain_apache_first_day_fallback_used', count(*)::text
FROM :"target_schema".sofa2_first_day
WHERE brain_gcs_apache_day1_fallback_flag
UNION ALL
SELECT 'brain_apache_first_day_fallback_applied_to_sensitivity', count(*)::text
FROM :"target_schema".sofa2_first_day
WHERE brain_apache_day1_fallback_applied_to_sensitivity_flag
UNION ALL
SELECT 'brain_missing_after_apache_fallback', count(*)::text
FROM :"target_schema".sofa2_first_day
WHERE brain_missing_after_apache_fallback_flag
ORDER BY metric;

-- First-day organ-max governance checks added after 2026-06-20 decision.
WITH hourly_max AS (
    SELECT
        patientunitstayid,
        MAX(respiration_24hours_default) AS respiration_24hours_default,
        MAX(cardiovascular_24hours_default) AS cardiovascular_24hours_default,
        MAX(hemostasis_24hours_lab48_rescue) AS hemostasis_24hours_lab48_rescue,
        MAX(liver_24hours_lab48_rescue) AS liver_24hours_lab48_rescue,
        MAX(brain_24hours_default) AS brain_24hours_default,
        MAX(kidney_score) AS kidney_score
    FROM :"target_schema".sofa2_hourly
    WHERE hr BETWEEN 0 AND :max_hour
    GROUP BY patientunitstayid
)
SELECT
    'first_day_organmax_component_mismatch' AS metric,
    count(*) FILTER (WHERE fd.respiration_24hours_default IS DISTINCT FROM hm.respiration_24hours_default) AS respiration_mismatch,
    count(*) FILTER (WHERE fd.cardiovascular_24hours_default IS DISTINCT FROM hm.cardiovascular_24hours_default) AS cardiovascular_mismatch,
    count(*) FILTER (WHERE fd.hemostasis_24hours_lab48_rescue IS DISTINCT FROM hm.hemostasis_24hours_lab48_rescue) AS hemostasis_mismatch,
    count(*) FILTER (WHERE fd.liver_24hours_lab48_rescue IS DISTINCT FROM hm.liver_24hours_lab48_rescue) AS liver_mismatch,
    count(*) FILTER (WHERE fd.brain_24hours_default IS DISTINCT FROM hm.brain_24hours_default) AS brain_hourly_mismatch_before_apache_fallback,
    count(*) FILTER (WHERE fd.kidney_score IS DISTINCT FROM hm.kidney_score) AS kidney_mismatch
FROM :"target_schema".sofa2_first_day fd
JOIN hourly_max hm USING (patientunitstayid);

SELECT
    'first_day_total_organmax_sum_mismatch' AS metric,
    count(*) AS mismatch_rows
FROM :"target_schema".sofa2_first_day
WHERE sofa2_total_default_first_day IS DISTINCT FROM (
    COALESCE(respiration_24hours_default, 0)
  + COALESCE(cardiovascular_24hours_default, 0)
  + COALESCE(hemostasis_24hours_lab48_rescue, 0)
  + COALESCE(liver_24hours_lab48_rescue, 0)
  + COALESCE(brain_24hours_default_first_day, 0)
  + COALESCE(kidney_score, 0)
);

SELECT
    'first_day_total_default_alias_mismatch' AS metric,
    count(*) AS mismatch_rows
FROM :"target_schema".sofa2_first_day
WHERE sofa2_total_default IS DISTINCT FROM sofa2_total_default_first_day;

SELECT
    'first_day_organmax_minus_snapshot_delta_distribution' AS metric,
    snapshot_total_delta_organmax_minus_snapshot AS delta,
    count(*) AS stays
FROM :"target_schema".sofa2_first_day
GROUP BY 1, 2
ORDER BY 1, 2;

SELECT
    'kidney_uorate_missing_not_zero_check' AS metric,
    count(*) FILTER (
        WHERE uo_mlkghr_6hr = 0
           OR uo_mlkghr_12hr = 0
           OR uo_mlkghr_24hr = 0
    ) AS zero_rate_rows,
    count(*) FILTER (
        WHERE uo_mlkghr_6hr IS NULL
          AND uo_mlkghr_12hr IS NULL
          AND uo_mlkghr_24hr IS NULL
          AND kidney_urine_score_raw IS NULL
    ) AS missing_rate_missing_score_rows,
    count(*) FILTER (
        WHERE uo_mlkghr_6hr IS NULL
          AND uo_mlkghr_12hr IS NULL
          AND uo_mlkghr_24hr IS NULL
          AND kidney_urine_score_raw = 0
    ) AS missing_rate_zero_score_rows
FROM :"target_schema".sofa2_stage_kidney_raw;

SELECT
    'kidney_uorate_distribution' AS metric,
    rate_name,
    count(*) FILTER (WHERE rate_value IS NOT NULL) AS nonnull_rows,
    percentile_cont(0.01) WITHIN GROUP (ORDER BY rate_value) FILTER (WHERE rate_value IS NOT NULL) AS p01,
    percentile_cont(0.50) WITHIN GROUP (ORDER BY rate_value) FILTER (WHERE rate_value IS NOT NULL) AS p50,
    percentile_cont(0.99) WITHIN GROUP (ORDER BY rate_value) FILTER (WHERE rate_value IS NOT NULL) AS p99,
    max(rate_value) FILTER (WHERE rate_value IS NOT NULL) AS max_value
FROM (
    SELECT 'uo_mlkghr_6hr' AS rate_name, uo_mlkghr_6hr AS rate_value
    FROM :"target_schema".sofa2_stage_kidney_raw
    UNION ALL
    SELECT 'uo_mlkghr_12hr', uo_mlkghr_12hr
    FROM :"target_schema".sofa2_stage_kidney_raw
    UNION ALL
    SELECT 'uo_mlkghr_24hr', uo_mlkghr_24hr
    FROM :"target_schema".sofa2_stage_kidney_raw
) r
GROUP BY 1, 2
ORDER BY 1, 2;

SELECT
    'kidney_weight_source_distribution' AS metric,
    COALESCE(kidney_weight_source, 'missing') AS kidney_weight_source,
    count(*) AS rows
FROM :"target_schema".sofa2_stage_kidney_raw
GROUP BY 1, 2
ORDER BY 1, 3 DESC;

SELECT
    'kidney_urine_event_extreme_flags' AS metric,
    count(*) FILTER (WHERE kidney_uo_high_event_flag) AS high_event_rows,
    count(*) FILTER (WHERE kidney_uo_extreme_event_excluded_flag) AS extreme_excluded_rows,
    count(*) FILTER (WHERE kidney_uo_score_uncertain) AS uncertain_rows
FROM :"target_schema".sofa2_stage_kidney_raw;
