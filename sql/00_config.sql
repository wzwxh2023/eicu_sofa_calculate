\set ON_ERROR_STOP on

-- Default configuration for the shareable eICU SOFA-1 SQL build.
-- Override at runtime, for example:
--   psql -v source_schema=eicuii -v target_schema=eicu_sofa -f sql/run_all.sql

\if :{?source_schema}
\else
\set source_schema eicuii
\endif

\if :{?target_schema}
\else
\set target_schema eicu_sofa
\endif

\if :{?max_hour}
\else
\set max_hour 23
\endif

\if :{?artifact_version}
\else
\set artifact_version 20260615_sofa1_triversion_v1
\endif

CREATE SCHEMA IF NOT EXISTS :"target_schema";
