\ir 00_config.sql

-- Human-readable QC summary for the reproduced eICU SOFA-1 artifact.

SELECT :"target_schema".assert_latest_eicu_sofa1();

SELECT 'first_day_rows' AS metric, count(*)::text AS value
FROM :"target_schema".sofa1_first_day
UNION ALL
SELECT 'hourly_rows', count(*)::text
FROM :"target_schema".sofa1_hourly
UNION ALL
SELECT 'first_day_unique_patientunitstayid', (count(*) = count(DISTINCT patientunitstayid))::text
FROM :"target_schema".sofa1_first_day
UNION ALL
SELECT 'hourly_unique_patientunitstayid_hr', (count(*) = count(DISTINCT (patientunitstayid, hr)))::text
FROM :"target_schema".sofa1_hourly
UNION ALL
SELECT 'lab48_rescue_gt_strict24_first_day', count(*)::text
FROM :"target_schema".sofa1_first_day
WHERE sofa1_total_lab48_rescue > sofa1_total_strict24
UNION ALL
SELECT 'full48_gt_strict24_first_day', count(*)::text
FROM :"target_schema".sofa1_first_day
WHERE sofa1_total_full48_exploratory > sofa1_total_strict24
UNION ALL
SELECT 'platelet_lab48_rescue_used_first_day', count(*)::text
FROM :"target_schema".sofa1_first_day
WHERE platelet_lab48_rescue_used
UNION ALL
SELECT 'bilirubin_lab48_rescue_used_first_day', count(*)::text
FROM :"target_schema".sofa1_first_day
WHERE bilirubin_lab48_rescue_used
ORDER BY metric;

SELECT
    sofa1_total_lab48_rescue - sofa1_total_strict24 AS delta_lab48_minus_strict24,
    count(*) AS stays
FROM :"target_schema".sofa1_first_day
GROUP BY 1
ORDER BY 1;

SELECT
    sofa1_total_full48_exploratory - sofa1_total_strict24 AS delta_full48_minus_strict24,
    count(*) AS stays
FROM :"target_schema".sofa1_first_day
GROUP BY 1
ORDER BY 1;
