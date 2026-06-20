\ir 00_config.sql

SELECT 'hourly_grid_rows' AS metric, count(*)::text AS value
FROM :"target_schema".sofa2_hourly_grid
UNION ALL
SELECT 'hourly_grid_stays', count(DISTINCT patientunitstayid)::text
FROM :"target_schema".sofa2_hourly_grid
UNION ALL
SELECT 'hourly_grid_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_hourly_grid
UNION ALL
SELECT 'lab_component_rows', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
UNION ALL
SELECT 'lab_component_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_hourly_lab_components
UNION ALL
SELECT 'hr23_platelet_strict24_evidence_stays', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
WHERE hr = 23 AND platelet_min_strict24 IS NOT NULL
UNION ALL
SELECT 'hr23_platelet_lab48_rescue_used_stays', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
WHERE hr = 23 AND platelet_lab48_rescue_used
UNION ALL
SELECT 'hr23_bilirubin_strict24_evidence_stays', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
WHERE hr = 23 AND bilirubin_max_strict24 IS NOT NULL
UNION ALL
SELECT 'hr23_bilirubin_lab48_rescue_used_stays', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
WHERE hr = 23 AND bilirubin_lab48_rescue_used
UNION ALL
SELECT 'platelet_rescue_with_strict_evidence_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
WHERE platelet_lab48_rescue_used AND platelet_strict24_has_evidence
UNION ALL
SELECT 'bilirubin_rescue_with_strict_evidence_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
WHERE bilirubin_lab48_rescue_used AND bilirubin_strict24_has_evidence
UNION ALL
SELECT 'lab_component_score_out_of_range', count(*)::text
FROM :"target_schema".sofa2_hourly_lab_components
WHERE hemostasis_24hours_lab48_rescue NOT BETWEEN 0 AND 4
   OR liver_24hours_lab48_rescue NOT BETWEEN 0 AND 4
UNION ALL
SELECT 'resp_support_rows', count(*)::text
FROM :"target_schema".sofa2_stage_resp_support
UNION ALL
SELECT 'resp_support_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_stage_resp_support
UNION ALL
SELECT 'resp_oxygenation_rows', count(*)::text
FROM :"target_schema".sofa2_stage_resp_oxygenation
UNION ALL
SELECT 'resp_oxygenation_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_stage_resp_oxygenation
UNION ALL
SELECT 'resp_component_rows', count(*)::text
FROM :"target_schema".sofa2_hourly_resp_components
UNION ALL
SELECT 'resp_component_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_hourly_resp_components
UNION ALL
SELECT 'resp_component_score_out_of_range', count(*)::text
FROM :"target_schema".sofa2_hourly_resp_components
WHERE respiration_24hours_default NOT BETWEEN 0 AND 4
UNION ALL
SELECT 'resp_sf_used_with_spo2_ge_98_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_resp_components
WHERE pf_1h_latest IS NULL
  AND sf_1h_latest IS NOT NULL
  AND raw_spo2 >= 98
  AND respiration_hourly_default > 0
UNION ALL
SELECT 'resp_score34_without_support_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_resp_components
WHERE respiration_hourly_default IN (3, 4)
  AND NOT support_any_advanced
UNION ALL
SELECT 'cv_stage_rows', count(*)::text
FROM :"target_schema".sofa2_stage_cv_raw
UNION ALL
SELECT 'cv_stage_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_stage_cv_raw
UNION ALL
SELECT 'cv_component_rows', count(*)::text
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'cv_component_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'cv_component_score_out_of_range', count(*)::text
FROM :"target_schema".sofa2_hourly_cv_components
WHERE cardiovascular_24hours_default NOT BETWEEN 0 AND 4
UNION ALL
SELECT 'cv_map_fallback_used_despite_mech_or_vaso_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_cv_components
WHERE cv_map_fallback_used
  AND (cv_mech_support_any OR any_vasoactive)
UNION ALL
SELECT 'brain_stage_rows', count(*)::text
FROM :"target_schema".sofa2_stage_brain_raw
UNION ALL
SELECT 'brain_stage_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_stage_brain_raw
UNION ALL
SELECT 'brain_component_rows', count(*)::text
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_component_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_component_score_out_of_range', count(*)::text
FROM :"target_schema".sofa2_hourly_brain_components
WHERE brain_24hours_default NOT BETWEEN 0 AND 4
UNION ALL
SELECT 'brain_sedated_previous_missing_raw_not_zero_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_brain_components
WHERE brain_sedation_previous_gcs_missing
  AND brain_score_gcs_raw <> 0
UNION ALL
SELECT 'brain_delirium_lift_above_one_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_brain_components
WHERE brain_delirium_med_on
  AND brain_score_gcs_raw = 0
  AND brain_final_raw_hourly_score <> 1
UNION ALL
SELECT 'brain_delirium_changed_nonzero_gcs_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_brain_components
WHERE brain_delirium_med_on
  AND brain_score_gcs_raw IS DISTINCT FROM 0
  AND brain_final_raw_hourly_score IS DISTINCT FROM brain_score_gcs_raw
UNION ALL
SELECT 'kidney_stage_rows', count(*)::text
FROM :"target_schema".sofa2_stage_kidney_raw
UNION ALL
SELECT 'kidney_stage_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_stage_kidney_raw
UNION ALL
SELECT 'kidney_component_rows', count(*)::text
FROM :"target_schema".sofa2_hourly_kidney_components
UNION ALL
SELECT 'kidney_component_unique_key', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa2_hourly_kidney_components
UNION ALL
SELECT 'kidney_component_score_out_of_range', count(*)::text
FROM :"target_schema".sofa2_hourly_kidney_components
WHERE kidney_score NOT BETWEEN 0 AND 4
UNION ALL
SELECT 'kidney_rrt_score_not_four_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_kidney_components
WHERE (kidney_rrt_source_apache OR kidney_rrt_source_treatment OR kidney_rrt_source_dialysistotal)
  AND kidney_hourly_raw <> 4
UNION ALL
SELECT 'kidney_virtual_rrt_metabolic_not_four_violation', count(*)::text
FROM :"target_schema".sofa2_hourly_kidney_components
WHERE kidney_virtual_rrt_metabolic_criterion
  AND kidney_hourly_raw <> 4
UNION ALL
SELECT 'kidney_observed_duration_sensitivity_anuria_without_count_guard', count(*)::text
FROM :"target_schema".sofa2_hourly_kidney_components
WHERE kidney_anuria_no_count_sensitivity
  AND NOT kidney_anuria_count_guard_pass
  AND kidney_urine_score_main_eicu_observed_duration_22_30h = 3
ORDER BY metric;

WITH first_day AS (
    SELECT DISTINCT ON (patientunitstayid) *
    FROM :"target_schema".sofa2_hourly_lab_components
    ORDER BY patientunitstayid, (hr = :max_hour) DESC, hr DESC
)
SELECT 'first_day_lab_snapshot_stays' AS metric, count(*)::text AS value
FROM first_day
UNION ALL
SELECT 'first_day_platelet_strict24_has_evidence', count(*)::text
FROM first_day
WHERE platelet_strict24_has_evidence
UNION ALL
SELECT 'first_day_platelet_lab48_rescue_used', count(*)::text
FROM first_day
WHERE platelet_lab48_rescue_used
UNION ALL
SELECT 'first_day_bilirubin_strict24_has_evidence', count(*)::text
FROM first_day
WHERE bilirubin_strict24_has_evidence
UNION ALL
SELECT 'first_day_bilirubin_lab48_rescue_used', count(*)::text
FROM first_day
WHERE bilirubin_lab48_rescue_used
UNION ALL
SELECT 'first_day_latest_hour_less_than_max_hour', count(*)::text
FROM first_day
WHERE hr < :max_hour
ORDER BY metric;

SELECT
    'support_any_advanced' AS flag,
    count(*) FILTER (WHERE support_any_advanced) AS hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE support_any_advanced) AS stays
FROM :"target_schema".sofa2_stage_resp_support
UNION ALL
SELECT 'support_vent_interval', count(*) FILTER (WHERE support_vent_interval), count(DISTINCT patientunitstayid) FILTER (WHERE support_vent_interval)
FROM :"target_schema".sofa2_stage_resp_support
UNION ALL
SELECT 'support_intubated', count(*) FILTER (WHERE support_intubated), count(DISTINCT patientunitstayid) FILTER (WHERE support_intubated)
FROM :"target_schema".sofa2_stage_resp_support
UNION ALL
SELECT 'support_tracheostomy', count(*) FILTER (WHERE support_tracheostomy), count(DISTINCT patientunitstayid) FILTER (WHERE support_tracheostomy)
FROM :"target_schema".sofa2_stage_resp_support
UNION ALL
SELECT 'support_niv_cpap', count(*) FILTER (WHERE support_niv_cpap), count(DISTINCT patientunitstayid) FILTER (WHERE support_niv_cpap)
FROM :"target_schema".sofa2_stage_resp_support
UNION ALL
SELECT 'support_hfnc', count(*) FILTER (WHERE support_hfnc), count(DISTINCT patientunitstayid) FILTER (WHERE support_hfnc)
FROM :"target_schema".sofa2_stage_resp_support
ORDER BY flag;

SELECT
    'pf_1h_latest_available' AS metric,
    count(*) FILTER (WHERE pf_1h_latest IS NOT NULL) AS hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE pf_1h_latest IS NOT NULL) AS stays
FROM :"target_schema".sofa2_stage_resp_oxygenation
UNION ALL
SELECT 'sf_1h_available', count(*) FILTER (WHERE sf_1h_latest IS NOT NULL), count(DISTINCT patientunitstayid) FILTER (WHERE sf_1h_latest IS NOT NULL)
FROM :"target_schema".sofa2_stage_resp_oxygenation
UNION ALL
SELECT 'sf_fallback_after_pf_missing', count(*) FILTER (WHERE sf_fallback_after_pf_missing), count(DISTINCT patientunitstayid) FILTER (WHERE sf_fallback_after_pf_missing)
FROM :"target_schema".sofa2_stage_resp_oxygenation
UNION ALL
SELECT 'pf_same_offset_available', count(*) FILTER (WHERE pf_same_offset IS NOT NULL), count(DISTINCT patientunitstayid) FILTER (WHERE pf_same_offset IS NOT NULL)
FROM :"target_schema".sofa2_stage_resp_oxygenation
UNION ALL
SELECT 'pf_rescue_120m_available', count(*) FILTER (WHERE pf_rescue_120m IS NOT NULL), count(DISTINCT patientunitstayid) FILTER (WHERE pf_rescue_120m IS NOT NULL)
FROM :"target_schema".sofa2_stage_resp_oxygenation
UNION ALL
SELECT 'support_positive_oxygenation_missing', count(*) FILTER (WHERE support_any_advanced AND pf_1h_latest IS NULL AND NOT sf_fallback_after_pf_missing), count(DISTINCT patientunitstayid) FILTER (WHERE support_any_advanced AND pf_1h_latest IS NULL AND NOT sf_fallback_after_pf_missing)
FROM :"target_schema".sofa2_hourly_resp_components
ORDER BY metric;

SELECT
    'respiration_24hours_default' AS component,
    respiration_24hours_default AS score,
    count(*) AS hours
FROM :"target_schema".sofa2_hourly_resp_components
GROUP BY 1, 2
ORDER BY component, score NULLS LAST;

SELECT
    'cv_mech_support_any' AS flag,
    count(*) FILTER (WHERE cv_mech_support_any) AS hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE cv_mech_support_any) AS stays
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'any_vasoactive', count(*) FILTER (WHERE any_vasoactive), count(DISTINCT patientunitstayid) FILTER (WHERE any_vasoactive)
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'ne_epi_dose_unknown', count(*) FILTER (WHERE ne_epi_dose_unknown_flag), count(DISTINCT patientunitstayid) FILTER (WHERE ne_epi_dose_unknown_flag)
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'vaso_999_sentinel', count(*) FILTER (WHERE vaso_999_sentinel_flag), count(DISTINCT patientunitstayid) FILTER (WHERE vaso_999_sentinel_flag)
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'vaso_carry_capped', count(*) FILTER (WHERE vaso_carry_capped_flag), count(DISTINCT patientunitstayid) FILTER (WHERE vaso_carry_capped_flag)
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'cv_map_fallback_used', count(*) FILTER (WHERE cv_map_fallback_used), count(DISTINCT patientunitstayid) FILTER (WHERE cv_map_fallback_used)
FROM :"target_schema".sofa2_hourly_cv_components
UNION ALL
SELECT 'cv_no_cv_evidence', count(*) FILTER (WHERE cv_no_cv_evidence), count(DISTINCT patientunitstayid) FILTER (WHERE cv_no_cv_evidence)
FROM :"target_schema".sofa2_hourly_cv_components
ORDER BY flag;

SELECT
    'cardiovascular_24hours_default' AS component,
    cardiovascular_24hours_default AS score,
    count(*) AS hours
FROM :"target_schema".sofa2_hourly_cv_components
GROUP BY 1, 2
ORDER BY component, score NULLS LAST;

SELECT
    'brain_gcs_source' AS flag,
    COALESCE(brain_score_gcs_source, 'missing') AS value,
    count(*) AS hours,
    count(DISTINCT patientunitstayid) AS stays
FROM :"target_schema".sofa2_hourly_brain_components
GROUP BY 1, 2
ORDER BY hours DESC;

SELECT
    'brain_is_sedated' AS flag,
    count(*) FILTER (WHERE brain_is_sedated) AS hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE brain_is_sedated) AS stays
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_sedation_locf_used', count(*) FILTER (WHERE brain_sedation_locf_used), count(DISTINCT patientunitstayid) FILTER (WHERE brain_sedation_locf_used)
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_sedation_previous_gcs_missing', count(*) FILTER (WHERE brain_sedation_previous_gcs_missing), count(DISTINCT patientunitstayid) FILTER (WHERE brain_sedation_previous_gcs_missing)
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_delirium_med_on', count(*) FILTER (WHERE brain_delirium_med_on), count(DISTINCT patientunitstayid) FILTER (WHERE brain_delirium_med_on)
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_delirium_med_prn_only', count(*) FILTER (WHERE brain_delirium_med_prn_only_flag), count(DISTINCT patientunitstayid) FILTER (WHERE brain_delirium_med_prn_only_flag)
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_delirium_med_nonprn_sensitivity', count(*) FILTER (WHERE brain_delirium_med_nonprn_only_sensitivity), count(DISTINCT patientunitstayid) FILTER (WHERE brain_delirium_med_nonprn_only_sensitivity)
FROM :"target_schema".sofa2_hourly_brain_components
UNION ALL
SELECT 'brain_admissiondrug_antipsychotic_sensitivity', count(*) FILTER (WHERE brain_delirium_med_admissiondrug_sensitivity_flag), count(DISTINCT patientunitstayid) FILTER (WHERE brain_delirium_med_admissiondrug_sensitivity_flag)
FROM :"target_schema".sofa2_hourly_brain_components
ORDER BY flag;

SELECT
    'brain_24hours_default' AS component,
    brain_24hours_default AS score,
    count(*) AS hours
FROM :"target_schema".sofa2_hourly_brain_components
GROUP BY 1, 2
ORDER BY component, score NULLS LAST;

SELECT
    'kidney_evidence_flag' AS flag,
    count(*) FILTER (WHERE kidney_creatinine_max_1h IS NOT NULL) AS creatinine_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_creatinine_max_1h IS NOT NULL) AS creatinine_stays,
    count(*) FILTER (WHERE kidney_urine_score_raw IS NOT NULL) AS urine_score_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_urine_score_raw IS NOT NULL) AS urine_score_stays,
    count(*) FILTER (WHERE kidney_rrt_source_apache OR kidney_rrt_source_treatment OR kidney_rrt_source_dialysistotal) AS rrt_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_rrt_source_apache OR kidney_rrt_source_treatment OR kidney_rrt_source_dialysistotal) AS rrt_stays,
    count(*) FILTER (WHERE kidney_virtual_rrt_metabolic_criterion) AS virtual_rrt_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_virtual_rrt_metabolic_criterion) AS virtual_rrt_stays
FROM :"target_schema".sofa2_hourly_kidney_components;

SELECT
    'kidney_urine_main_score' AS component,
    kidney_urine_score_main_eicu_observed_duration_22_30h AS score,
    count(*) AS hours,
    count(DISTINCT patientunitstayid) AS stays
FROM :"target_schema".sofa2_hourly_kidney_components
GROUP BY 1, 2
ORDER BY component, score NULLS LAST;

SELECT
    'kidney_urine_flag' AS flag,
    count(*) FILTER (WHERE kidney_6h_has_input) AS has_6h_input_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_6h_has_input) AS has_6h_input_stays,
    count(*) FILTER (WHERE kidney_12h_has_input) AS has_12h_input_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_12h_has_input) AS has_12h_input_stays,
    count(*) FILTER (WHERE kidney_24h_has_input) AS has_24h_input_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_24h_has_input) AS has_24h_input_stays,
    count(*) FILTER (WHERE kidney_anuria_count_guard_pass) AS anuria_guard_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_anuria_count_guard_pass) AS anuria_guard_stays,
    count(*) FILTER (WHERE kidney_uo_score_uncertain) AS uncertain_hours,
    count(DISTINCT patientunitstayid) FILTER (WHERE kidney_uo_score_uncertain) AS uncertain_stays
FROM :"target_schema".sofa2_hourly_kidney_components;

SELECT
    'kidney_score' AS component,
    kidney_score AS score,
    count(*) AS hours
FROM :"target_schema".sofa2_hourly_kidney_components
GROUP BY 1, 2
ORDER BY component, score NULLS LAST;

SELECT
    'hemostasis_24hours_lab48_rescue' AS component,
    hemostasis_24hours_lab48_rescue AS score,
    count(*) AS hours
FROM :"target_schema".sofa2_hourly_lab_components
GROUP BY 1, 2
UNION ALL
SELECT
    'liver_24hours_lab48_rescue' AS component,
    liver_24hours_lab48_rescue AS score,
    count(*) AS hours
FROM :"target_schema".sofa2_hourly_lab_components
GROUP BY 1, 2
ORDER BY component, score NULLS LAST;
