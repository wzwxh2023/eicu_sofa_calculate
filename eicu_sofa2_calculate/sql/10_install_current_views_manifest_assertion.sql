\ir 00_config.sql

DROP VIEW IF EXISTS :"target_schema".sofa2_hourly_current CASCADE;
DROP VIEW IF EXISTS :"target_schema".sofa2_first_day_current CASCADE;
DROP TABLE IF EXISTS :"target_schema".sofa2_artifact_manifest CASCADE;

CREATE TABLE :"target_schema".sofa2_artifact_manifest AS
SELECT
    :'artifact_version'::text AS artifact_version,
    CURRENT_TIMESTAMP AS built_at,
    :'source_schema'::text AS source_schema,
    :'target_schema'::text AS target_schema,
    :max_hour::int AS max_hour,
    'internal_qc_external_review_triaged_pending_user_promotion'::text AS validation_status,
    'default_total_is_policy_named_no_naked_sofa2_total'::text AS total_column_policy,
    (SELECT count(*) FROM :"target_schema".sofa2_hourly) AS hourly_rows,
    (SELECT count(DISTINCT patientunitstayid) FROM :"target_schema".sofa2_hourly) AS hourly_stays,
    (SELECT count(*) FROM :"target_schema".sofa2_first_day) AS first_day_rows,
    (SELECT count(DISTINCT patientunitstayid) FROM :"target_schema".sofa2_first_day) AS first_day_stays;

ALTER TABLE :"target_schema".sofa2_artifact_manifest
    ADD PRIMARY KEY (artifact_version);

CREATE VIEW :"target_schema".sofa2_hourly_current AS
SELECT h.*
FROM :"target_schema".sofa2_hourly h
JOIN (
    SELECT artifact_version
    FROM :"target_schema".sofa2_artifact_manifest
    ORDER BY built_at DESC, artifact_version DESC
    LIMIT 1
) latest USING (artifact_version);

CREATE VIEW :"target_schema".sofa2_first_day_current AS
SELECT f.*
FROM :"target_schema".sofa2_first_day f
JOIN (
    SELECT artifact_version
    FROM :"target_schema".sofa2_artifact_manifest
    ORDER BY built_at DESC, artifact_version DESC
    LIMIT 1
) latest USING (artifact_version);

CREATE OR REPLACE FUNCTION :"target_schema".assert_latest_eicu_sofa2(expected_artifact_version text DEFAULT :'artifact_version'::text)
RETURNS void
LANGUAGE plpgsql
SET search_path = :"target_schema"
AS $$
DECLARE
    manifest_row record;
    actual_hourly_rows bigint;
    actual_first_day_rows bigint;
BEGIN
    SELECT *
    INTO manifest_row
    FROM sofa2_artifact_manifest
    WHERE artifact_version = expected_artifact_version;

    IF manifest_row IS NULL THEN
        RAISE EXCEPTION 'SOFA-2 artifact version % is not present in manifest', expected_artifact_version;
    END IF;

    SELECT count(*)
    INTO actual_hourly_rows
    FROM sofa2_hourly
    WHERE artifact_version = expected_artifact_version;

    IF actual_hourly_rows <> manifest_row.hourly_rows THEN
        RAISE EXCEPTION 'SOFA-2 hourly row count mismatch for version %: manifest %, actual %',
            expected_artifact_version, manifest_row.hourly_rows, actual_hourly_rows;
    END IF;

    SELECT count(*)
    INTO actual_first_day_rows
    FROM sofa2_first_day
    WHERE artifact_version = expected_artifact_version;

    IF actual_first_day_rows <> manifest_row.first_day_rows THEN
        RAISE EXCEPTION 'SOFA-2 first-day row count mismatch for version %: manifest %, actual %',
            expected_artifact_version, manifest_row.first_day_rows, actual_first_day_rows;
    END IF;

    IF manifest_row.validation_status NOT IN (
        'partial_internal_qc_pending_external_review',
        'internal_qc_external_review_triaged_pending_user_promotion'
    ) THEN
        RAISE EXCEPTION 'Unexpected SOFA-2 validation status: %', manifest_row.validation_status;
    END IF;
END;
$$;

COMMENT ON TABLE :"target_schema".sofa2_artifact_manifest IS
    'SOFA-2 artifact manifest. validation_status records internal QC/external review triage state; downstream promotion still requires explicit user decision.';
