\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_stage_kidney_raw CASCADE;

CREATE TEMP TABLE tmp_sofa2_kidney_weight AS
WITH admission AS (
    SELECT
        patientunitstayid,
        admissionweight::numeric AS kidney_weight_used,
        'patient_admissionweight'::text AS kidney_weight_source,
        1 AS source_priority
    FROM :"source_schema".patient
    WHERE admissionweight BETWEEN 20 AND 300
),
pivoted AS (
    SELECT DISTINCT ON (patientunitstayid)
        patientunitstayid,
        weight::numeric AS kidney_weight_used,
        'pivoted_weights_' || COALESCE(weight_type, source_table, 'unknown') AS kidney_weight_source,
        2 AS source_priority
    FROM :"source_schema".pivoted_weights
    WHERE weight BETWEEN 20 AND 300
    ORDER BY
        patientunitstayid,
        CASE WHEN lower(weight_type) = 'admit' THEN 1 WHEN lower(weight_type) = 'daily' THEN 2 ELSE 3 END,
        ABS(COALESCE(chartoffset, 0)),
        chartoffset NULLS LAST
),
combined AS (
    SELECT * FROM admission
    UNION ALL
    SELECT * FROM pivoted
)
SELECT DISTINCT ON (patientunitstayid)
    patientunitstayid,
    kidney_weight_used,
    kidney_weight_source
FROM combined
ORDER BY patientunitstayid, source_priority;

CREATE UNIQUE INDEX ON tmp_sofa2_kidney_weight(patientunitstayid);

CREATE TEMP TABLE tmp_sofa2_kidney_labs AS
WITH parsed AS (
    SELECT
        l.patientunitstayid,
        l.labresultoffset,
        l.labname,
        l.labresult,
        l.labresulttext,
        COALESCE(
            l.labresult,
            CASE
                WHEN l.labresulttext ~ '^[<>]?[[:space:]]*[0-9]+(\.[0-9]+)?$'
                THEN substring(l.labresulttext FROM '[0-9]+(\.[0-9]+)?')::numeric
                ELSE NULL
            END
        ) AS parsed_value
    FROM :"source_schema".lab l
    WHERE l.labresultoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND l.labname IN ('creatinine', 'potassium', 'bicarbonate', 'pH')
),
valid AS (
    SELECT
        patientunitstayid,
        labresultoffset,
        labname,
        labresult,
        labresulttext,
        CASE
            WHEN labname = 'creatinine' AND parsed_value BETWEEN 0.05 AND 30 THEN parsed_value
            WHEN labname = 'potassium' AND parsed_value BETWEEN 1 AND 15 THEN parsed_value
            WHEN labname = 'bicarbonate' AND parsed_value BETWEEN 1 AND 80 THEN parsed_value
            WHEN labname = 'pH' AND parsed_value BETWEEN 6.5 AND 7.8 THEN parsed_value
            ELSE NULL
        END AS valid_value,
        (parsed_value IS NOT NULL) AS kidney_lab_parsed_flag
    FROM parsed
)
SELECT *
FROM valid
WHERE valid_value IS NOT NULL;

CREATE INDEX ON tmp_sofa2_kidney_labs(patientunitstayid, labresultoffset, labname);

CREATE TEMP TABLE tmp_sofa2_kidney_labs_hourly AS
WITH ranked AS (
    SELECT
        g.patientunitstayid,
        g.hr,
        l.labname,
        l.valid_value,
        l.labresultoffset,
        ROW_NUMBER() OVER (
            PARTITION BY g.patientunitstayid, g.hr, l.labname
            ORDER BY
                CASE
                    WHEN l.labname IN ('creatinine', 'potassium') THEN l.valid_value
                    ELSE -l.valid_value
                END DESC,
                l.labresultoffset DESC
        ) AS rn
    FROM :"target_schema".sofa2_hourly_grid g
    JOIN tmp_sofa2_kidney_labs l
      ON l.patientunitstayid = g.patientunitstayid
     AND l.labresultoffset > g.hour_startoffset
     AND l.labresultoffset <= g.hour_endoffset
)
SELECT
    g.patientunitstayid,
    g.hr,
    MAX(r.valid_value) FILTER (WHERE r.labname = 'creatinine' AND r.rn = 1) AS kidney_creatinine_max_1h,
    MAX(r.labresultoffset) FILTER (WHERE r.labname = 'creatinine' AND r.rn = 1) AS kidney_creatinine_offset,
    MAX(r.valid_value) FILTER (WHERE r.labname = 'potassium' AND r.rn = 1) AS kidney_potassium_max_1h,
    MAX(r.labresultoffset) FILTER (WHERE r.labname = 'potassium' AND r.rn = 1) AS kidney_potassium_offset,
    MAX(r.valid_value) FILTER (WHERE r.labname = 'bicarbonate' AND r.rn = 1) AS kidney_bicarbonate_min_1h,
    MAX(r.labresultoffset) FILTER (WHERE r.labname = 'bicarbonate' AND r.rn = 1) AS kidney_bicarbonate_offset,
    MAX(r.valid_value) FILTER (WHERE r.labname = 'pH' AND r.rn = 1) AS kidney_ph_min_1h,
    MAX(r.labresultoffset) FILTER (WHERE r.labname = 'pH' AND r.rn = 1) AS kidney_ph_offset
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN ranked r USING (patientunitstayid, hr)
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_kidney_labs_hourly(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_kidney_uo_events AS
WITH raw AS (
    SELECT
        i.patientunitstayid,
        i.intakeoutputoffset AS chartoffset,
        i.cellvaluenumeric,
        (i.cellvaluenumeric > 3000) AS kidney_uo_high_event_flag,
        (i.cellvaluenumeric > 5000) AS kidney_uo_extreme_event_excluded_flag
    FROM :"source_schema".intakeoutput i
    JOIN :"source_schema".patient p USING (patientunitstayid)
    WHERE i.intakeoutputoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND (p.unitdischargeoffset IS NULL OR i.intakeoutputoffset <= p.unitdischargeoffset)
      AND i.cellvaluenumeric BETWEEN 0 AND 10000
      AND i.cellpath ILIKE '%|Output (ml)|%'
      AND lower(i.celllabel) ~ '(urine|urinary|void|foley|catheter|urethral)'
      AND lower(i.celllabel) !~ '(count|occurrence|number)'
),
by_offset AS (
    SELECT
        patientunitstayid,
        chartoffset,
        SUM(cellvaluenumeric) FILTER (WHERE cellvaluenumeric BETWEEN 0 AND 5000) AS uo_sum_at_offset,
        COUNT(*) FILTER (WHERE cellvaluenumeric BETWEEN 0 AND 5000) AS raw_rows_at_offset,
        BOOL_OR(kidney_uo_high_event_flag) AS kidney_uo_high_event_flag,
        BOOL_OR(kidney_uo_extreme_event_excluded_flag) AS kidney_uo_extreme_event_excluded_flag
    FROM raw
    GROUP BY patientunitstayid, chartoffset
),
ordered AS (
    SELECT
        *,
        LAG(chartoffset) OVER (PARTITION BY patientunitstayid ORDER BY chartoffset) AS previous_chartoffset,
        MIN(chartoffset) OVER (PARTITION BY patientunitstayid) AS first_urine_offset
    FROM by_offset
    WHERE uo_sum_at_offset IS NOT NULL
)
SELECT
    patientunitstayid,
    chartoffset,
    CASE WHEN chartoffset = 0 THEN 0 ELSE GREATEST(CEIL(chartoffset / 60.0)::int - 1, 0) END AS hr,
    uo_sum_at_offset,
    raw_rows_at_offset,
    previous_chartoffset,
    first_urine_offset AS kidney_uo_first_gap_min,
    (previous_chartoffset IS NULL) AS kidney_uo_is_first_event,
    CASE
        WHEN previous_chartoffset IS NULL THEN GREATEST(chartoffset, 0)
        ELSE GREATEST(chartoffset - previous_chartoffset, 0)
    END AS tm_since_last_uo_min,
    kidney_uo_high_event_flag,
    kidney_uo_extreme_event_excluded_flag
FROM ordered;

CREATE INDEX ON tmp_sofa2_kidney_uo_events(patientunitstayid, chartoffset);
CREATE INDEX ON tmp_sofa2_kidney_uo_events(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_kidney_uo_windows AS
SELECT
    e.patientunitstayid,
    e.hr,
    e.chartoffset,
    w.kidney_weight_used,
    w.kidney_weight_source,
    e.kidney_uo_first_gap_min,
    e.kidney_uo_high_event_flag,
    e.kidney_uo_extreme_event_excluded_flag,
    u6.kidney_uo_sum_6h,
    u6.kidney_uo_tm_6hr,
    u6.kidney_uo_cnt_6h,
    u6.kidney_uo_max_gap_6h_min,
    u12.kidney_uo_sum_12h,
    u12.kidney_uo_tm_12hr,
    u12.kidney_uo_cnt_12h,
    u12.kidney_uo_max_gap_12h_min,
    u24.kidney_uo_sum_24h,
    u24.kidney_uo_tm_24hr,
    u24.kidney_uo_cnt_24h,
    u24.kidney_uo_max_gap_24h_min,
    u12.kidney_uo_sum_12h AS kidney_uo_sum_obs_6_12,
    u12.kidney_uo_tm_12hr AS kidney_uo_obs_h_6_12,
    u12.kidney_uo_cnt_12h AS kidney_uo_cnt_obs_6_12,
    obs30.kidney_uo_sum_obs_30h,
    obs30.kidney_uo_obs_h_ge12_30,
    obs30.kidney_uo_cnt_obs_30h,
    u6clock.kidney_uo_sum_fixed_6h,
    u6clock.kidney_uo_cnt_fixed_6h,
    u12clock.kidney_uo_sum_fixed_12h,
    u12clock.kidney_uo_cnt_fixed_12h,
    u24clock.kidney_uo_sum_fixed_24h,
    u24clock.kidney_uo_cnt_fixed_24h
FROM tmp_sofa2_kidney_uo_events e
LEFT JOIN tmp_sofa2_kidney_weight w USING (patientunitstayid)
LEFT JOIN LATERAL (
    SELECT
        SUM(u.uo_sum_at_offset) AS kidney_uo_sum_6h,
        SUM(u.tm_since_last_uo_min) / 60.0 AS kidney_uo_tm_6hr,
        COUNT(*) AS kidney_uo_cnt_6h,
        MAX(u.tm_since_last_uo_min) AS kidney_uo_max_gap_6h_min
    FROM tmp_sofa2_kidney_uo_events u
    WHERE u.patientunitstayid = e.patientunitstayid
      AND u.chartoffset <= e.chartoffset
      AND u.chartoffset > e.chartoffset - 360
) u6 ON true
LEFT JOIN LATERAL (
    SELECT
        SUM(u.uo_sum_at_offset) AS kidney_uo_sum_12h,
        SUM(u.tm_since_last_uo_min) / 60.0 AS kidney_uo_tm_12hr,
        COUNT(*) AS kidney_uo_cnt_12h,
        MAX(u.tm_since_last_uo_min) AS kidney_uo_max_gap_12h_min
    FROM tmp_sofa2_kidney_uo_events u
    WHERE u.patientunitstayid = e.patientunitstayid
      AND u.chartoffset <= e.chartoffset
      AND u.chartoffset > e.chartoffset - 720
) u12 ON true
LEFT JOIN LATERAL (
    SELECT
        SUM(u.uo_sum_at_offset) AS kidney_uo_sum_24h,
        SUM(u.tm_since_last_uo_min) / 60.0 AS kidney_uo_tm_24hr,
        COUNT(*) AS kidney_uo_cnt_24h,
        MAX(u.tm_since_last_uo_min) AS kidney_uo_max_gap_24h_min
    FROM tmp_sofa2_kidney_uo_events u
    WHERE u.patientunitstayid = e.patientunitstayid
      AND u.chartoffset <= e.chartoffset
      AND u.chartoffset > e.chartoffset - 1440
) u24 ON true
LEFT JOIN LATERAL (
    SELECT
        SUM(u.uo_sum_at_offset) AS kidney_uo_sum_obs_30h,
        SUM(u.tm_since_last_uo_min) / 60.0 AS kidney_uo_obs_h_ge12_30,
        COUNT(*) AS kidney_uo_cnt_obs_30h
    FROM tmp_sofa2_kidney_uo_events u
    WHERE u.patientunitstayid = e.patientunitstayid
      AND u.chartoffset <= e.chartoffset
      AND u.chartoffset > e.chartoffset - 1800
) obs30 ON true
LEFT JOIN LATERAL (
    SELECT
        SUM(u.uo_sum_at_offset) AS kidney_uo_sum_fixed_6h,
        COUNT(*) AS kidney_uo_cnt_fixed_6h
    FROM tmp_sofa2_kidney_uo_events u
    WHERE u.patientunitstayid = e.patientunitstayid
      AND u.chartoffset <= e.chartoffset
      AND u.chartoffset > e.chartoffset - 360
) u6clock ON true
LEFT JOIN LATERAL (
    SELECT
        SUM(u.uo_sum_at_offset) AS kidney_uo_sum_fixed_12h,
        COUNT(*) AS kidney_uo_cnt_fixed_12h
    FROM tmp_sofa2_kidney_uo_events u
    WHERE u.patientunitstayid = e.patientunitstayid
      AND u.chartoffset <= e.chartoffset
      AND u.chartoffset > e.chartoffset - 720
) u12clock ON true
LEFT JOIN LATERAL (
    SELECT
        SUM(u.uo_sum_at_offset) AS kidney_uo_sum_fixed_24h,
        COUNT(*) AS kidney_uo_cnt_fixed_24h
    FROM tmp_sofa2_kidney_uo_events u
    WHERE u.patientunitstayid = e.patientunitstayid
      AND u.chartoffset <= e.chartoffset
      AND u.chartoffset > e.chartoffset - 1440
) u24clock ON true;

CREATE INDEX ON tmp_sofa2_kidney_uo_windows(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_kidney_urine_hourly AS
WITH scored AS (
    SELECT
        *,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_tm_6hr >= 6
            THEN kidney_uo_sum_6h / kidney_weight_used / kidney_uo_tm_6hr
            ELSE NULL
        END AS uo_mlkghr_6hr,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_tm_12hr >= 12
            THEN kidney_uo_sum_12h / kidney_weight_used / kidney_uo_tm_12hr
            ELSE NULL
        END AS uo_mlkghr_12hr,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_tm_24hr >= 24
            THEN kidney_uo_sum_24h / kidney_weight_used / kidney_uo_tm_24hr
            ELSE NULL
        END AS uo_mlkghr_24hr,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_obs_h_6_12 > 0
            THEN kidney_uo_sum_obs_6_12 / kidney_weight_used / kidney_uo_obs_h_6_12
            ELSE NULL
        END AS kidney_uo_rate_6_12,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_obs_h_ge12_30 > 0
            THEN kidney_uo_sum_obs_30h / kidney_weight_used / kidney_uo_obs_h_ge12_30
            ELSE NULL
        END AS kidney_uo_rate_ge12_30,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_obs_h_ge12_30 > 0
            THEN kidney_uo_sum_obs_30h / kidney_weight_used / kidney_uo_obs_h_ge12_30
            ELSE NULL
        END AS kidney_uo_rate_22_30,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_cnt_fixed_6h > 0
            THEN kidney_uo_sum_fixed_6h / kidney_weight_used / 6.0
            ELSE NULL
        END AS kidney_rate_6h,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_cnt_fixed_12h > 0
            THEN kidney_uo_sum_fixed_12h / kidney_weight_used / 12.0
            ELSE NULL
        END AS kidney_rate_12h,
        CASE
            WHEN kidney_weight_used IS NOT NULL AND kidney_uo_cnt_fixed_24h > 0
            THEN kidney_uo_sum_fixed_24h / kidney_weight_used / 24.0
            ELSE NULL
        END AS kidney_rate_24h
    FROM tmp_sofa2_kidney_uo_windows
),
finalised AS (
    SELECT
        *,
        (kidney_uo_tm_6hr >= 6) AS kidney_6h_has_input,
        (kidney_uo_tm_12hr >= 12) AS kidney_12h_has_input,
        (kidney_uo_tm_24hr >= 24) AS kidney_24h_has_input,
        (kidney_uo_tm_12hr >= 12 AND kidney_uo_sum_12h = 0) AS kidney_anuria_12h,
        (kidney_uo_obs_h_ge12_30 >= 12 AND kidney_uo_obs_h_ge12_30 <= 30 AND kidney_uo_sum_obs_30h = 0) AS kidney_anuria_no_count_sensitivity,
        (kidney_uo_tm_12hr >= 12 AND kidney_uo_sum_12h = 0 AND kidney_uo_cnt_12h >= 2) AS kidney_anuria_count_guard_pass,
        GREATEST(
            COALESCE(kidney_uo_max_gap_6h_min, 0),
            COALESCE(kidney_uo_max_gap_12h_min, 0),
            COALESCE(kidney_uo_max_gap_24h_min, 0)
        ) AS kidney_uo_max_gap_min
    FROM scored
),
event_scored AS (
    SELECT
        *,
        CASE
            WHEN uo_mlkghr_24hr < 0.3 THEN 3
            WHEN kidney_anuria_12h THEN 3
            WHEN uo_mlkghr_12hr < 0.5 THEN 2
            WHEN uo_mlkghr_6hr < 0.5 THEN 1
            WHEN uo_mlkghr_6hr IS NOT NULL OR uo_mlkghr_12hr IS NOT NULL OR uo_mlkghr_24hr IS NOT NULL THEN 0
            ELSE NULL
        END AS kidney_urine_score_event_mimic_uorate_aligned,
        CASE
            WHEN kidney_uo_obs_h_ge12_30 BETWEEN 22 AND 30 AND kidney_uo_sum_obs_30h > 0 AND kidney_uo_rate_22_30 < 0.3 THEN 3
            WHEN kidney_anuria_no_count_sensitivity THEN 3
            WHEN kidney_uo_obs_h_ge12_30 >= 12 AND kidney_uo_obs_h_ge12_30 <= 30 AND kidney_uo_rate_ge12_30 < 0.5 THEN 2
            WHEN kidney_uo_obs_h_6_12 >= 6 AND kidney_uo_obs_h_6_12 < 12 AND kidney_uo_rate_6_12 < 0.5 THEN 1
            WHEN (kidney_uo_obs_h_6_12 >= 6 AND kidney_uo_obs_h_6_12 < 12)
              OR (kidney_uo_obs_h_ge12_30 >= 12 AND kidney_uo_obs_h_ge12_30 <= 30)
              OR (kidney_uo_obs_h_ge12_30 BETWEEN 22 AND 30) THEN 0
            ELSE NULL
        END AS kidney_urine_score_main_eicu_observed_duration_22_30h,
        CASE
            WHEN kidney_rate_24h < 0.3 THEN 3
            WHEN kidney_uo_sum_fixed_12h = 0 AND kidney_uo_cnt_fixed_12h >= 2 THEN 3
            WHEN kidney_rate_12h < 0.5 THEN 2
            WHEN kidney_rate_6h < 0.5 THEN 1
            WHEN kidney_uo_cnt_fixed_6h > 0 OR kidney_uo_cnt_fixed_12h > 0 OR kidney_uo_cnt_fixed_24h > 0 THEN 0
            ELSE NULL
        END AS kidney_urine_fixed_clock_sensitivity_score
    FROM finalised
),
ranked_hourly_events AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY patientunitstayid, hr
            ORDER BY
                kidney_urine_score_event_mimic_uorate_aligned DESC NULLS LAST,
                uo_mlkghr_24hr ASC NULLS LAST,
                uo_mlkghr_12hr ASC NULLS LAST,
                uo_mlkghr_6hr ASC NULLS LAST,
                chartoffset DESC
        ) AS rn
    FROM event_scored
),
hourly AS (
    SELECT
        patientunitstayid,
        hr,
        chartoffset AS kidney_uo_endpoint_offset,
        kidney_weight_used,
        kidney_weight_source,
        kidney_uo_first_gap_min,
        kidney_uo_high_event_flag,
        kidney_uo_extreme_event_excluded_flag,
        kidney_uo_sum_6h,
        kidney_uo_sum_12h,
        kidney_uo_sum_24h,
        kidney_uo_cnt_6h,
        kidney_uo_cnt_12h,
        kidney_uo_cnt_24h,
        kidney_uo_obs_h_6_12,
        kidney_uo_obs_h_ge12_30,
        kidney_uo_obs_h_ge12_30 AS kidney_uo_obs_h_22_30,
        kidney_uo_rate_6_12,
        kidney_uo_rate_ge12_30,
        kidney_uo_rate_ge12_30 AS kidney_uo_rate_22_30,
        uo_mlkghr_6hr,
        uo_mlkghr_12hr,
        uo_mlkghr_24hr,
        kidney_rate_6h,
        kidney_rate_12h,
        kidney_rate_24h,
        kidney_uo_cnt_fixed_6h,
        kidney_uo_cnt_fixed_12h,
        kidney_uo_cnt_fixed_24h,
        kidney_anuria_12h,
        kidney_anuria_count_guard_pass,
        kidney_anuria_no_count_sensitivity,
        kidney_urine_score_main_eicu_observed_duration_22_30h,
        kidney_urine_fixed_clock_sensitivity_score,
        kidney_uo_max_gap_min,
        kidney_6h_has_input,
        kidney_12h_has_input,
        kidney_24h_has_input
    FROM ranked_hourly_events
    WHERE rn = 1
)
SELECT
    patientunitstayid,
    hr,
    kidney_uo_endpoint_offset,
    kidney_weight_used,
    kidney_weight_source,
    kidney_uo_sum_6h,
    kidney_uo_sum_12h,
    kidney_uo_sum_24h,
    kidney_uo_cnt_6h,
    kidney_uo_cnt_12h,
    kidney_uo_cnt_24h,
    kidney_uo_obs_h_6_12,
    kidney_uo_obs_h_ge12_30,
    kidney_uo_obs_h_22_30,
    kidney_uo_rate_6_12,
    kidney_uo_rate_ge12_30,
    kidney_uo_rate_22_30,
    uo_mlkghr_6hr,
    uo_mlkghr_12hr,
    uo_mlkghr_24hr,
    kidney_rate_6h,
    kidney_rate_12h,
    kidney_rate_24h,
    kidney_uo_cnt_fixed_6h,
    kidney_uo_cnt_fixed_12h,
    kidney_uo_cnt_fixed_24h,
    CASE
        WHEN uo_mlkghr_24hr < 0.3 THEN 3
        WHEN kidney_anuria_12h THEN 3
        WHEN uo_mlkghr_12hr < 0.5 THEN 2
        WHEN uo_mlkghr_6hr < 0.5 THEN 1
        WHEN uo_mlkghr_6hr IS NOT NULL OR uo_mlkghr_12hr IS NOT NULL OR uo_mlkghr_24hr IS NOT NULL THEN 0
        ELSE NULL
    END AS kidney_urine_score_raw,
    CASE
        WHEN uo_mlkghr_24hr < 0.3 THEN 3
        WHEN kidney_anuria_12h THEN 3
        WHEN uo_mlkghr_12hr < 0.5 THEN 2
        WHEN uo_mlkghr_6hr < 0.5 THEN 1
        WHEN uo_mlkghr_6hr IS NOT NULL OR uo_mlkghr_12hr IS NOT NULL OR uo_mlkghr_24hr IS NOT NULL THEN 0
        ELSE NULL
    END AS kidney_urine_score_default_mimic_uorate_aligned,
    kidney_urine_score_main_eicu_observed_duration_22_30h,
    kidney_urine_score_main_eicu_observed_duration_22_30h AS kidney_urine_observed_duration_sensitivity_score,
    kidney_urine_fixed_clock_sensitivity_score,
    kidney_uo_max_gap_min,
    GREATEST(COALESCE(kidney_uo_cnt_6h, 0), COALESCE(kidney_uo_cnt_12h, 0), COALESCE(kidney_uo_cnt_24h, 0)) AS kidney_uo_n_events,
    kidney_uo_first_gap_min,
    (kidney_uo_max_gap_min > 720 OR GREATEST(COALESCE(kidney_uo_cnt_6h, 0), COALESCE(kidney_uo_cnt_12h, 0), COALESCE(kidney_uo_cnt_24h, 0)) < 2) AS kidney_uo_score_uncertain,
    kidney_anuria_count_guard_pass,
    kidney_anuria_no_count_sensitivity,
    kidney_uo_high_event_flag,
    kidney_uo_extreme_event_excluded_flag,
    kidney_6h_has_input,
    kidney_12h_has_input,
    kidney_24h_has_input,
    'default_mimic_iv_event_anchored_rolling_rate; first_event_interval_icu_admission_to_first_urine; legacy_observed_duration_fields_are_sensitivity_provenance'::text AS uo_cell_semantics
FROM hourly;

CREATE UNIQUE INDEX ON tmp_sofa2_kidney_urine_hourly(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_kidney_rrt_hourly AS
WITH treatment_events AS (
    SELECT
        patientunitstayid,
        CASE WHEN treatmentoffset = 0 THEN 0 ELSE GREATEST(CEIL(treatmentoffset / 60.0)::int - 1, 0) END AS hr
    FROM :"source_schema".treatment
    WHERE treatmentoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND lower(treatmentstring) ~ '(dialysis|hemodialysis|haemodialysis|crrt|cvvh|cvvhd|cvvhdf|renal replacement|ultrafiltration)'
      AND lower(treatmentstring) !~ '(no dialysis|without dialysis|not on dialysis)'
),
dialysistotal_events AS (
    SELECT
        patientunitstayid,
        CASE WHEN intakeoutputoffset = 0 THEN 0 ELSE GREATEST(CEIL(intakeoutputoffset / 60.0)::int - 1, 0) END AS hr
    FROM :"source_schema".intakeoutput
    WHERE intakeoutputoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND dialysistotal > 0
)
SELECT
    g.patientunitstayid,
    g.hr,
    (COALESCE(a.dialysis, 0) = 1) AS kidney_rrt_source_apache,
    COALESCE(BOOL_OR(te.patientunitstayid IS NOT NULL), FALSE) AS kidney_rrt_source_treatment,
    COALESCE(BOOL_OR(de.patientunitstayid IS NOT NULL), FALSE) AS kidney_rrt_source_dialysistotal
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN :"source_schema".apacheapsvar a USING (patientunitstayid)
LEFT JOIN treatment_events te USING (patientunitstayid, hr)
LEFT JOIN dialysistotal_events de USING (patientunitstayid, hr)
GROUP BY g.patientunitstayid, g.hr, a.dialysis;

CREATE UNIQUE INDEX ON tmp_sofa2_kidney_rrt_hourly(patientunitstayid, hr);

CREATE TABLE :"target_schema".sofa2_stage_kidney_raw AS
WITH joined AS (
    SELECT
        g.patientunitstayid,
        g.hr,
        g.hour_startoffset,
        g.hour_endoffset,
        l.kidney_creatinine_max_1h,
        l.kidney_creatinine_offset,
        l.kidney_potassium_max_1h,
        l.kidney_potassium_offset,
        l.kidney_bicarbonate_min_1h,
        l.kidney_bicarbonate_offset,
        l.kidney_ph_min_1h,
        l.kidney_ph_offset,
        u.kidney_uo_endpoint_offset,
        u.kidney_weight_used,
        u.kidney_weight_source,
        u.kidney_uo_sum_6h,
        u.kidney_uo_sum_12h,
        u.kidney_uo_sum_24h,
        u.kidney_uo_cnt_6h,
        u.kidney_uo_cnt_12h,
        u.kidney_uo_cnt_24h,
        u.kidney_uo_obs_h_6_12,
        u.kidney_uo_obs_h_ge12_30,
        u.kidney_uo_obs_h_22_30,
        u.kidney_uo_rate_6_12,
        u.kidney_uo_rate_ge12_30,
        u.kidney_uo_rate_22_30,
        u.uo_mlkghr_6hr,
        u.uo_mlkghr_12hr,
        u.uo_mlkghr_24hr,
        u.kidney_rate_6h,
        u.kidney_rate_12h,
        u.kidney_rate_24h,
        u.kidney_uo_cnt_fixed_6h,
        u.kidney_uo_cnt_fixed_12h,
        u.kidney_uo_cnt_fixed_24h,
        u.kidney_urine_score_raw,
        u.kidney_urine_score_default_mimic_uorate_aligned,
        u.kidney_urine_score_main_eicu_observed_duration_22_30h,
        u.kidney_urine_observed_duration_sensitivity_score,
        u.kidney_urine_fixed_clock_sensitivity_score,
        u.kidney_uo_max_gap_min,
        u.kidney_uo_n_events,
        u.kidney_uo_first_gap_min,
        u.kidney_uo_score_uncertain,
        u.kidney_anuria_count_guard_pass,
        u.kidney_anuria_no_count_sensitivity,
        u.kidney_uo_high_event_flag,
        u.kidney_uo_extreme_event_excluded_flag,
        u.kidney_6h_has_input,
        u.kidney_12h_has_input,
        u.kidney_24h_has_input,
        u.uo_cell_semantics,
        r.kidney_rrt_source_apache,
        r.kidney_rrt_source_treatment,
        r.kidney_rrt_source_dialysistotal
    FROM :"target_schema".sofa2_hourly_grid g
    LEFT JOIN tmp_sofa2_kidney_labs_hourly l USING (patientunitstayid, hr)
    LEFT JOIN tmp_sofa2_kidney_urine_hourly u USING (patientunitstayid, hr)
    LEFT JOIN tmp_sofa2_kidney_rrt_hourly r USING (patientunitstayid, hr)
),
scored AS (
    SELECT
        *,
        CASE
            WHEN kidney_creatinine_max_1h > 3.5 THEN 3
            WHEN kidney_creatinine_max_1h > 2.0 THEN 2
            WHEN kidney_creatinine_max_1h > 1.2 THEN 1
            WHEN kidney_creatinine_max_1h IS NOT NULL THEN 0
            ELSE NULL
        END AS kidney_creatinine_raw,
        (
            kidney_creatinine_max_1h > 1.2
            AND (
                kidney_potassium_max_1h >= 6
                OR (kidney_ph_min_1h <= 7.2 AND kidney_bicarbonate_min_1h <= 12)
            )
        ) AS kidney_virtual_rrt_metabolic_criterion,
        (
            kidney_creatinine_max_1h > 1.2
            AND uo_mlkghr_12hr IS NOT NULL
            AND uo_mlkghr_12hr < 0.3
        ) AS kidney_virtual_rrt_oliguria_candidate,
        (
            kidney_rrt_source_apache
            OR kidney_rrt_source_treatment
            OR kidney_rrt_source_dialysistotal
        ) AS kidney_rrt_on
    FROM joined
)
SELECT
    *,
    CASE WHEN kidney_rrt_on THEN 4 ELSE NULL END AS kidney_rrt_score_raw,
    CASE
        WHEN kidney_rrt_on THEN 4
        WHEN kidney_virtual_rrt_metabolic_criterion THEN 4
        ELSE NULLIF(GREATEST(
            COALESCE(kidney_creatinine_raw, -1),
            COALESCE(kidney_urine_score_raw, -1)
        ), -1)
    END AS kidney_hourly_raw,
    CASE
        WHEN kidney_rrt_on THEN 'observed_rrt'
        WHEN kidney_virtual_rrt_metabolic_criterion THEN 'virtual_rrt_metabolic'
        WHEN NULLIF(GREATEST(COALESCE(kidney_creatinine_raw, -1), COALESCE(kidney_urine_score_raw, -1)), -1) IS NULL THEN 'missing'
        WHEN NULLIF(GREATEST(COALESCE(kidney_creatinine_raw, -1), COALESCE(kidney_urine_score_raw, -1)), -1) = 0 THEN 'normal_evidence'
        WHEN COALESCE(kidney_urine_score_raw, -1) > COALESCE(kidney_creatinine_raw, -1) THEN 'urine_or_anuria'
        WHEN kidney_creatinine_raw IS NOT NULL THEN 'creatinine'
        WHEN kidney_urine_score_raw IS NOT NULL THEN 'urine_or_anuria'
        ELSE 'missing'
    END AS kidney_hourly_score_source,
    'same_hour_lab_window_(hour_endoffset_minus_60_to_hour_endoffset]'::text AS kidney_virtual_rrt_metabolic_window_policy
FROM scored;

ALTER TABLE :"target_schema".sofa2_stage_kidney_raw
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_stage_kidney_raw_patient_idx
    ON :"target_schema".sofa2_stage_kidney_raw(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_stage_kidney_raw IS
    'SOFA-2 kidney hourly raw score inputs: creatinine, MIMIC-IV-style event-anchored rolling urine-output-rate, RRT evidence, and virtual RRT metabolic criterion. First urine event interval is ICU-admission-to-first-urine, matching the event-duration convention used for rate denominators. Legacy observed-duration urine fields are retained only as sensitivity/provenance and do not drive default kidney scoring.';
