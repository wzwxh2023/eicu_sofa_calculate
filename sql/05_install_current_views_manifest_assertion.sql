\ir 00_config.sql

-- Install governed current interfaces for the reproduced eICU SOFA-1 artifact.

DROP VIEW IF EXISTS :"target_schema".sofa1_first_day_current CASCADE;
DROP VIEW IF EXISTS :"target_schema".sofa1_hourly_current CASCADE;
DROP VIEW IF EXISTS :"target_schema".sofa1_first_day_current_primary CASCADE;

CREATE OR REPLACE VIEW :"target_schema".sofa1_first_day_current AS
SELECT * FROM :"target_schema".sofa1_first_day;

CREATE OR REPLACE VIEW :"target_schema".sofa1_hourly_current AS
SELECT * FROM :"target_schema".sofa1_hourly;

COMMENT ON TABLE :"target_schema".sofa1_first_day IS
  'eICU SOFA-1 first-day tri-version artifact; primary/default is lab48_rescue.';
COMMENT ON TABLE :"target_schema".sofa1_hourly IS
  'eICU SOFA-1 hourly tri-version artifact; primary/default is lab48_rescue.';
COMMENT ON VIEW :"target_schema".sofa1_first_day_current IS
  'Current eICU SOFA-1 first-day view. Run assert_latest_eicu_sofa1() before downstream use.';
COMMENT ON VIEW :"target_schema".sofa1_hourly_current IS
  'Current eICU SOFA-1 hourly view. Run assert_latest_eicu_sofa1() before downstream use.';

CREATE TABLE IF NOT EXISTS :"target_schema".sofa1_artifact_manifest (
    artifact_version TEXT PRIMARY KEY,
    artifact_name TEXT NOT NULL,
    primary_policy TEXT NOT NULL,
    secondary_policy TEXT NOT NULL,
    exploratory_policy TEXT NOT NULL,
    first_day_table TEXT NOT NULL,
    hourly_table TEXT NOT NULL,
    source_schema TEXT NOT NULL,
    first_day_rows BIGINT NOT NULL,
    hourly_rows BIGINT NOT NULL,
    is_current BOOLEAN NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

UPDATE :"target_schema".sofa1_artifact_manifest
SET is_current = false
WHERE artifact_name = 'eicu_sofa1';

INSERT INTO :"target_schema".sofa1_artifact_manifest (
    artifact_version,
    artifact_name,
    primary_policy,
    secondary_policy,
    exploratory_policy,
    first_day_table,
    hourly_table,
    source_schema,
    first_day_rows,
    hourly_rows,
    is_current
)
SELECT
    :'artifact_version',
    'eicu_sofa1',
    'lab48_rescue',
    'strict24',
    'full48_exploratory',
    :'target_schema' || '.sofa1_first_day_current',
    :'target_schema' || '.sofa1_hourly_current',
    :'source_schema',
    (SELECT count(*) FROM :"target_schema".sofa1_first_day),
    (SELECT count(*) FROM :"target_schema".sofa1_hourly),
    true
ON CONFLICT (artifact_version) DO UPDATE SET
    primary_policy = EXCLUDED.primary_policy,
    secondary_policy = EXCLUDED.secondary_policy,
    exploratory_policy = EXCLUDED.exploratory_policy,
    first_day_table = EXCLUDED.first_day_table,
    hourly_table = EXCLUDED.hourly_table,
    source_schema = EXCLUDED.source_schema,
    first_day_rows = EXCLUDED.first_day_rows,
    hourly_rows = EXCLUDED.hourly_rows,
    is_current = EXCLUDED.is_current,
    created_at = now();

CREATE OR REPLACE FUNCTION :"target_schema".assert_latest_eicu_sofa1(
    expected_artifact_version TEXT DEFAULT :'artifact_version',
    expected_primary_policy TEXT DEFAULT 'lab48_rescue'
) RETURNS void
LANGUAGE plpgsql
SET search_path = :"target_schema", pg_temp
AS $$
DECLARE
    m RECORD;
    fd_count BIGINT;
    hr_count BIGINT;
    required_count INTEGER;
    naked_count INTEGER;
    bad_monotonic BIGINT;
    bad_keys BIGINT;
BEGIN
    SELECT *
    INTO m
    FROM sofa1_artifact_manifest
    WHERE artifact_name = 'eicu_sofa1' AND is_current
    ORDER BY created_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No current eICU SOFA-1 artifact manifest row';
    END IF;
    IF m.artifact_version <> expected_artifact_version THEN
        RAISE EXCEPTION 'eICU SOFA-1 artifact mismatch: got %, expected %',
            m.artifact_version, expected_artifact_version;
    END IF;
    IF m.primary_policy <> expected_primary_policy THEN
        RAISE EXCEPTION 'eICU SOFA-1 primary policy mismatch: got %, expected %',
            m.primary_policy, expected_primary_policy;
    END IF;
    IF to_regclass(m.first_day_table) IS NULL OR to_regclass(m.hourly_table) IS NULL THEN
        RAISE EXCEPTION 'Current eICU SOFA-1 view/table is missing';
    END IF;

    EXECUTE format('SELECT count(*) FROM %s', to_regclass(m.first_day_table)) INTO fd_count;
    EXECUTE format('SELECT count(*) FROM %s', to_regclass(m.hourly_table)) INTO hr_count;
    IF fd_count <> m.first_day_rows OR hr_count <> m.hourly_rows THEN
        RAISE EXCEPTION 'eICU SOFA-1 row count mismatch: first_day %/% hourly %/%',
            fd_count, m.first_day_rows, hr_count, m.hourly_rows;
    END IF;

    SELECT count(*) INTO required_count
    FROM information_schema.columns
    WHERE table_schema = current_schema()
      AND table_name IN ('sofa1_first_day_current', 'sofa1_hourly_current')
      AND column_name = ANY(ARRAY[
          'sofa1_total_strict24',
          'sofa1_total_lab48_rescue',
          'sofa1_total_full48_exploratory'
      ]);
    IF required_count <> 6 THEN
        RAISE EXCEPTION 'Required tri-version SOFA-1 columns are missing';
    END IF;

    SELECT count(*) INTO naked_count
    FROM information_schema.columns
    WHERE table_schema = current_schema()
      AND table_name IN ('sofa1_first_day', 'sofa1_first_day_current', 'sofa1_hourly', 'sofa1_hourly_current')
      AND column_name = 'sofa1_total';
    IF naked_count <> 0 THEN
        RAISE EXCEPTION 'Forbidden naked sofa1_total exists in current SOFA-1 interfaces';
    END IF;

    EXECUTE format(
        'SELECT count(*) FROM %s WHERE sofa1_total_lab48_rescue < sofa1_total_strict24 OR sofa1_total_full48_exploratory < sofa1_total_lab48_rescue',
        to_regclass(m.first_day_table)
    ) INTO bad_monotonic;
    IF bad_monotonic <> 0 THEN
        RAISE EXCEPTION 'SOFA-1 policy monotonicity failed in first-day table: % rows', bad_monotonic;
    END IF;

    EXECUTE format(
        'SELECT count(*) FROM (SELECT patientunitstayid FROM %s GROUP BY patientunitstayid HAVING count(*) <> 1) x',
        to_regclass(m.first_day_table)
    ) INTO bad_keys;
    IF bad_keys <> 0 THEN
        RAISE EXCEPTION 'SOFA-1 first-day key uniqueness failed: % duplicate keys', bad_keys;
    END IF;
END;
$$;

COMMENT ON FUNCTION :"target_schema".assert_latest_eicu_sofa1(TEXT, TEXT) IS
  'Hard assertion for current eICU SOFA-1 DB interfaces. Run before downstream analysis.';

SELECT :"target_schema".assert_latest_eicu_sofa1();
