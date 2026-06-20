\ir 00_config.sql

-- Human-readable QC summary for the reproduced eICU SOFA-1 artifact.

SELECT :"target_schema".assert_latest_eicu_sofa1();

CREATE OR REPLACE FUNCTION pg_temp.assert_zero(check_name text, bad_count bigint)
RETURNS text
LANGUAGE plpgsql
AS $$
BEGIN
    IF bad_count <> 0 THEN
        RAISE EXCEPTION '% failed: % bad rows', check_name, bad_count;
    END IF;
    RETURN 'ok';
END;
$$;

WITH expected AS (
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
        MAX(renal_24hours) AS renal_first_day
    FROM :"target_schema".sofa1_hourly
    WHERE hr BETWEEN 0 AND 23
    GROUP BY patientunitstayid
), bad AS (
    SELECT f.patientunitstayid
    FROM :"target_schema".sofa1_first_day f
    JOIN expected e USING (patientunitstayid)
    WHERE COALESCE(f.respiration_24hours, -1) <> COALESCE(e.respiration_first_day, -1)
       OR COALESCE(f.coagulation_24hours_strict24, -1) <> COALESCE(e.coagulation_first_day_strict24, -1)
       OR COALESCE(f.coagulation_24hours_lab48_rescue, -1) <> COALESCE(e.coagulation_first_day_lab48_rescue, -1)
       OR COALESCE(f.coagulation_24hours_full48_exploratory, -1) <> COALESCE(e.coagulation_first_day_full48_exploratory, -1)
       OR COALESCE(f.liver_24hours_strict24, -1) <> COALESCE(e.liver_first_day_strict24, -1)
       OR COALESCE(f.liver_24hours_lab48_rescue, -1) <> COALESCE(e.liver_first_day_lab48_rescue, -1)
       OR COALESCE(f.liver_24hours_full48_exploratory, -1) <> COALESCE(e.liver_first_day_full48_exploratory, -1)
       OR COALESCE(f.cardiovascular_24hours, -1) <> COALESCE(e.cardiovascular_first_day, -1)
       OR COALESCE(f.cns_24hours, -1) <> COALESCE(e.cns_first_day_hourly, -1)
       OR COALESCE(f.renal_24hours, -1) <> COALESCE(e.renal_first_day, -1)
)
SELECT pg_temp.assert_zero('first_day_components_equal_hourly_organ_maxima', count(*))
FROM bad;

WITH bad AS (
    SELECT patientunitstayid
    FROM :"target_schema".sofa1_first_day
    WHERE sofa1_total_strict24 <> (
            COALESCE(respiration_24hours, 0)
            + COALESCE(coagulation_24hours_strict24, 0)
            + COALESCE(liver_24hours_strict24, 0)
            + COALESCE(cardiovascular_24hours, 0)
            + COALESCE(cns_24hours_snapshot, 0)
            + COALESCE(renal_24hours, 0)
        )::int
       OR sofa1_total_lab48_rescue <> (
            COALESCE(respiration_24hours, 0)
            + COALESCE(coagulation_24hours_lab48_rescue, 0)
            + COALESCE(liver_24hours_lab48_rescue, 0)
            + COALESCE(cardiovascular_24hours, 0)
            + COALESCE(cns_24hours_snapshot, 0)
            + COALESCE(renal_24hours, 0)
        )::int
       OR sofa1_total_full48_exploratory <> (
            COALESCE(respiration_24hours, 0)
            + COALESCE(coagulation_24hours_full48_exploratory, 0)
            + COALESCE(liver_24hours_full48_exploratory, 0)
            + COALESCE(cardiovascular_24hours, 0)
            + COALESCE(cns_24hours_snapshot, 0)
            + COALESCE(renal_24hours, 0)
        )::int
)
SELECT pg_temp.assert_zero('first_day_totals_equal_component_sums', count(*))
FROM bad;

WITH bad AS (
    SELECT patientunitstayid
    FROM :"target_schema".sofa1_first_day
    WHERE sofa1_total_strict24 NOT BETWEEN 0 AND 24
       OR sofa1_total_lab48_rescue NOT BETWEEN 0 AND 24
       OR sofa1_total_full48_exploratory NOT BETWEEN 0 AND 24
       OR respiration_24hours NOT BETWEEN 0 AND 4
       OR coagulation_24hours_strict24 NOT BETWEEN 0 AND 4
       OR coagulation_24hours_lab48_rescue NOT BETWEEN 0 AND 4
       OR coagulation_24hours_full48_exploratory NOT BETWEEN 0 AND 4
       OR liver_24hours_strict24 NOT BETWEEN 0 AND 4
       OR liver_24hours_lab48_rescue NOT BETWEEN 0 AND 4
       OR liver_24hours_full48_exploratory NOT BETWEEN 0 AND 4
       OR cardiovascular_24hours NOT BETWEEN 0 AND 4
       OR cns_24hours_snapshot NOT BETWEEN 0 AND 4
       OR renal_24hours NOT BETWEEN 0 AND 4
)
SELECT pg_temp.assert_zero('first_day_component_and_total_ranges', count(*))
FROM bad;

WITH bad AS (
    SELECT patientunitstayid
    FROM :"target_schema".sofa1_first_day
    GROUP BY patientunitstayid
    HAVING count(*) <> 1
)
SELECT pg_temp.assert_zero('first_day_one_row_per_patientunitstayid', count(*))
FROM bad;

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
    sofa1_total_lab48_rescue - sofa1_snapshot_total_lab48_rescue AS delta_corrected_lab48_minus_snapshot_lab48,
    count(*) AS stays
FROM :"target_schema".sofa1_first_day
GROUP BY 1
ORDER BY 1;

SELECT
    sofa1_total_strict24 - sofa1_snapshot_total_strict24 AS delta_corrected_strict_minus_snapshot_strict,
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
