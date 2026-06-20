\ir 00_config.sql

SELECT
    'error_count_check' AS metric,
    count(*) FILTER (
        WHERE kidney_score_fixed_clock_full_24hours NOT BETWEEN 0 AND 4
           OR kidney_score_strict_fixed_24h_24hours NOT BETWEEN 0 AND 4
           OR sofa2_total_kidney_fixed_clock_full NOT BETWEEN 0 AND 24
           OR sofa2_total_kidney_strict_fixed_24h NOT BETWEEN 0 AND 24
    ) AS hourly_out_of_range_rows,
    (
        SELECT count(*)
        FROM (
            SELECT patientunitstayid, hr
            FROM :"target_schema".sofa2_kidney_sensitivity_hourly
            GROUP BY patientunitstayid, hr
            HAVING count(*) > 1
        ) d
    ) AS hourly_duplicate_keys
FROM :"target_schema".sofa2_kidney_sensitivity_hourly;

SELECT
    'first_day_error_count_check' AS metric,
    count(*) FILTER (
        WHERE kidney_score_fixed_clock_full_24hours NOT BETWEEN 0 AND 4
           OR kidney_score_strict_fixed_24h_24hours NOT BETWEEN 0 AND 4
           OR sofa2_total_first_day_kidney_fixed_clock_full NOT BETWEEN 0 AND 24
           OR sofa2_total_first_day_kidney_strict_fixed_24h NOT BETWEEN 0 AND 24
    ) AS first_day_out_of_range_rows
FROM :"target_schema".sofa2_kidney_sensitivity_first_day;

SELECT
    'row_count_check' AS metric,
    (SELECT count(*) FROM :"target_schema".sofa2_hourly) AS sofa2_hourly_rows,
    (SELECT count(*) FROM :"target_schema".sofa2_kidney_sensitivity_hourly) AS kidney_sensitivity_hourly_rows,
    (SELECT count(*) FROM :"target_schema".sofa2_first_day) AS sofa2_first_day_rows,
    (SELECT count(*) FROM :"target_schema".sofa2_kidney_sensitivity_first_day) AS kidney_sensitivity_first_day_rows;

SELECT
    'kidney_score_distribution_hourly' AS metric,
    score_variant,
    score,
    count(*) AS hours
FROM (
    SELECT 'default' AS score_variant, kidney_score_default_24hours AS score
    FROM :"target_schema".sofa2_kidney_sensitivity_hourly
    UNION ALL
    SELECT 'fixed_clock_full', kidney_score_fixed_clock_full_24hours
    FROM :"target_schema".sofa2_kidney_sensitivity_hourly
    UNION ALL
    SELECT 'strict_fixed_24h', kidney_score_strict_fixed_24h_24hours
    FROM :"target_schema".sofa2_kidney_sensitivity_hourly
) x
GROUP BY 1, 2, 3
ORDER BY metric, score_variant, score;

SELECT
    'kidney_score_distribution_first_day' AS metric,
    score_variant,
    score,
    count(*) AS stays
FROM (
    SELECT 'default' AS score_variant, kidney_score_default_24hours AS score
    FROM :"target_schema".sofa2_kidney_sensitivity_first_day
    UNION ALL
    SELECT 'fixed_clock_full', kidney_score_fixed_clock_full_24hours
    FROM :"target_schema".sofa2_kidney_sensitivity_first_day
    UNION ALL
    SELECT 'strict_fixed_24h', kidney_score_strict_fixed_24h_24hours
    FROM :"target_schema".sofa2_kidney_sensitivity_first_day
) x
GROUP BY 1, 2, 3
ORDER BY metric, score_variant, score;

SELECT
    'kidney_delta_summary_first_day' AS metric,
    count(*) FILTER (WHERE kidney_delta_fixed_clock_full_minus_default <> 0) AS fixed_clock_diff_stays,
    count(*) FILTER (WHERE kidney_delta_fixed_clock_full_minus_default > 0) AS fixed_clock_higher_stays,
    count(*) FILTER (WHERE kidney_delta_fixed_clock_full_minus_default < 0) AS fixed_clock_lower_stays,
    count(*) FILTER (WHERE kidney_delta_strict_fixed_24h_minus_default <> 0) AS strict24_diff_stays,
    count(*) FILTER (WHERE kidney_delta_strict_fixed_24h_minus_default > 0) AS strict24_higher_stays,
    count(*) FILTER (WHERE kidney_delta_strict_fixed_24h_minus_default < 0) AS strict24_lower_stays
FROM :"target_schema".sofa2_kidney_sensitivity_first_day;

SELECT
    'kidney_urine_evidence_first_day' AS metric,
    count(*) FILTER (WHERE kidney_fixed_clock_has_urine_evidence) AS fixed_clock_urine_evidence_stays,
    count(*) FILTER (WHERE kidney_strict_fixed_24h_has_urine_evidence) AS strict24_urine_evidence_stays,
    count(*) FILTER (WHERE kidney_urine_score_main_eicu_observed_duration_22_30h IS NOT NULL) AS observed_duration_endpoint_stays,
    count(*) FILTER (WHERE kidney_urine_fixed_clock_sensitivity_score IS NOT NULL) AS fixed_clock_endpoint_stays,
    count(*) FILTER (WHERE kidney_urine_strict_fixed_24h_score IS NOT NULL) AS strict24_endpoint_stays
FROM :"target_schema".sofa2_kidney_sensitivity_first_day;

-- First-day sensitivity totals must use corrected non-kidney organ maxima,
-- not snapshot-total kidney replacement.
WITH expected AS (
    SELECT
        fd.patientunitstayid,
        (
            COALESCE(fd.respiration_24hours_default, 0)
          + COALESCE(fd.cardiovascular_24hours_default, 0)
          + COALESCE(fd.hemostasis_24hours_lab48_rescue, 0)
          + COALESCE(fd.liver_24hours_lab48_rescue, 0)
          + COALESCE(fd.brain_24hours_default_first_day, 0)
        )::integer AS non_kidney_organmax_sum
    FROM :"target_schema".sofa2_first_day fd
)
SELECT
    'first_day_sensitivity_total_organmax_sum_mismatch' AS metric,
    count(*) FILTER (
        WHERE k.sofa2_total_first_day_kidney_fixed_clock_full IS DISTINCT FROM
              e.non_kidney_organmax_sum + COALESCE(k.kidney_score_fixed_clock_full_24hours, 0)
    ) AS fixed_clock_full_mismatch,
    count(*) FILTER (
        WHERE k.sofa2_total_first_day_kidney_strict_fixed_24h IS DISTINCT FROM
              e.non_kidney_organmax_sum + COALESCE(k.kidney_score_strict_fixed_24h_24hours, 0)
    ) AS strict_fixed_24h_mismatch
FROM :"target_schema".sofa2_kidney_sensitivity_first_day k
JOIN expected e USING (patientunitstayid);
