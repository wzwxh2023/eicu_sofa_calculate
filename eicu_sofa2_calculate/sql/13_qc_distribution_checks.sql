\ir 00_config.sql

SELECT
    'sofa2_total_default_hourly' AS metric,
    sofa2_total_default AS score,
    count(*) AS hours
FROM :"target_schema".sofa2_hourly
GROUP BY 1, 2
ORDER BY metric, score;

SELECT
    'sofa2_total_default_first_day' AS metric,
    sofa2_total_default_first_day AS score,
    count(*) AS stays
FROM :"target_schema".sofa2_first_day
GROUP BY 1, 2
ORDER BY metric, score;

SELECT
    'component_missing_hourly' AS metric,
    count(*) FILTER (WHERE respiration_missing_flag) AS respiration_missing_hours,
    count(*) FILTER (WHERE cardiovascular_missing_flag) AS cardiovascular_missing_hours,
    count(*) FILTER (WHERE hemostasis_missing_flag) AS hemostasis_missing_hours,
    count(*) FILTER (WHERE liver_missing_flag) AS liver_missing_hours,
    count(*) FILTER (WHERE brain_missing_flag) AS brain_missing_hours,
    count(*) FILTER (WHERE kidney_missing_flag) AS kidney_missing_hours,
    count(*) FILTER (WHERE kidney_missing_sensitivity_flag) AS kidney_missing_sensitivity_hours
FROM :"target_schema".sofa2_hourly;

SELECT
    'first_day_component_distribution' AS metric,
    count(*) FILTER (WHERE respiration_24hours_default IS NULL) AS respiration_missing,
    count(*) FILTER (WHERE cardiovascular_24hours_default IS NULL) AS cardiovascular_missing,
    count(*) FILTER (WHERE hemostasis_24hours_lab48_rescue IS NULL) AS hemostasis_missing,
    count(*) FILTER (WHERE liver_24hours_lab48_rescue IS NULL) AS liver_missing,
    count(*) FILTER (WHERE brain_24hours_default_first_day IS NULL) AS brain_missing_after_apache,
    count(*) FILTER (WHERE kidney_score IS NULL) AS kidney_missing,
    count(*) FILTER (WHERE kidney_missing_sensitivity_flag) AS kidney_missing_sensitivity
FROM :"target_schema".sofa2_first_day;

SELECT *
FROM :"target_schema".sofa2_artifact_manifest;
