\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_hourly_grid;

CREATE TABLE :"target_schema".sofa2_hourly_grid AS
WITH patient_base AS (
    SELECT
        p.patientunitstayid,
        p.patienthealthsystemstayid,
        p.uniquepid,
        p.hospitalid,
        p.wardid,
        p.hospitaladmitoffset,
        p.unitdischargeoffset,
        p.admissionweight,
        CASE
            WHEN p.unitdischargeoffset IS NULL THEN true
            WHEN p.unitdischargeoffset <= 0 THEN true
            ELSE false
        END AS los_invalid_or_missing,
        CASE
            WHEN p.unitdischargeoffset IS NULL OR p.unitdischargeoffset <= 0 THEN 0
            ELSE LEAST(:max_hour, GREATEST(0, CEIL(p.unitdischargeoffset / 60.0)::int - 1))
        END AS max_grid_hr
    FROM :"source_schema".patient p
),
expanded AS (
    SELECT
        pb.*,
        gs.hr
    FROM patient_base pb
    CROSS JOIN LATERAL generate_series(0, pb.max_grid_hr) AS gs(hr)
)
SELECT
    patientunitstayid,
    patienthealthsystemstayid,
    uniquepid,
    hospitalid,
    wardid,
    hr,
    hr * 60 AS hour_startoffset,
    (hr + 1) * 60 AS hour_endoffset,
    hospitaladmitoffset,
    unitdischargeoffset,
    admissionweight,
    los_invalid_or_missing,
    max_grid_hr
FROM expanded;

ALTER TABLE :"target_schema".sofa2_hourly_grid
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_hourly_grid_patient_idx
    ON :"target_schema".sofa2_hourly_grid (patientunitstayid);

CREATE INDEX sofa2_hourly_grid_hour_endoffset_idx
    ON :"target_schema".sofa2_hourly_grid (hour_endoffset);

COMMENT ON TABLE :"target_schema".sofa2_hourly_grid IS
    'Hourly eICU SOFA-2 grid. One row per patientunitstayid + ICU hour through max_hour or discharge-derived final hour.';
