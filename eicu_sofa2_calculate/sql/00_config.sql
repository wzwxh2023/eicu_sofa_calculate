\set ON_ERROR_STOP on

-- Default configuration for the shareable eICU SOFA-2 SQL build.
-- Override at runtime, for example:
--   psql -v source_schema=eicuii -v target_schema=eicu_sofa2_dev_20260617 -f sql/run_all.sql

\if :{?source_schema}
\else
\set source_schema eicuii
\endif

\if :{?target_schema}
\else
\set target_schema eicu_sofa2
\endif

\if :{?max_hour}
\else
\set max_hour 23
\endif

\if :{?artifact_version}
\else
\set artifact_version 20260617_sofa2_rebuild_v1
\endif

CREATE SCHEMA IF NOT EXISTS :"target_schema";

COMMENT ON SCHEMA :"target_schema" IS 'eICU SOFA-2 rebuild artifacts. Not downstream-ready until internal QC and external SQL review triage pass.';
