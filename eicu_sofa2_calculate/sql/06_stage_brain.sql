\ir 00_config.sql

DROP TABLE IF EXISTS :"target_schema".sofa2_stage_brain_raw CASCADE;

CREATE TEMP TABLE tmp_sofa2_brain_sedation_intervals AS
WITH raw AS (
    SELECT
        i.patientunitstayid,
        i.infusionoffset,
        lower(i.drugname) AS drugname_lower,
        i.ctid AS source_ctid,
        CASE
            WHEN lower(i.drugname) LIKE '%propofol%' THEN 'propofol'
            WHEN lower(i.drugname) LIKE '%midazolam%' OR lower(i.drugname) LIKE '%versed%' THEN 'midazolam'
            WHEN lower(i.drugname) LIKE '%dexmedetomidine%' OR lower(i.drugname) LIKE '%dexmetetomidine%' OR lower(i.drugname) LIKE '%precedex%' THEN 'dexmedetomidine'
            WHEN lower(i.drugname) LIKE '%lorazepam%' OR lower(i.drugname) LIKE '%ativan%' THEN 'lorazepam'
            WHEN lower(i.drugname) LIKE '%ketamine%' THEN 'ketamine'
            WHEN lower(i.drugname) LIKE '%etomidate%' THEN 'etomidate'
            WHEN lower(i.drugname) LIKE '%pentobarbital%' THEN 'pentobarbital'
            ELSE NULL
        END AS sedative_class,
        CASE
            WHEN trim(i.drugrate) ~ '^[-+]?[0-9]*\.?[0-9]+$' THEN trim(i.drugrate)::numeric
            WHEN trim(i.infusionrate) ~ '^[-+]?[0-9]*\.?[0-9]+$' THEN trim(i.infusionrate)::numeric
            ELSE NULL
        END AS rate_num,
        trim(i.drugrate) AS drugrate_text,
        trim(i.infusionrate) AS infusionrate_text
    FROM :"source_schema".infusiondrug i
    WHERE i.infusionoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND lower(i.drugname) ~ '(propofol|midazolam|versed|dexmedetomidine|dexmetetomidine|precedex|lorazepam|ativan|ketamine|etomidate|pentobarbital)'
),
positive AS (
    SELECT *
    FROM raw
    WHERE sedative_class IS NOT NULL
      AND (
          rate_num > 0
          OR (
              COALESCE(NULLIF(drugrate_text, ''), NULLIF(infusionrate_text, '')) IS NOT NULL
              AND lower(COALESCE(NULLIF(drugrate_text, ''), NULLIF(infusionrate_text, ''))) NOT IN ('0', '0.0', 'off', 'stop', 'stopped')
          )
      )
),
ordered AS (
    SELECT
        *,
        LAG(infusionoffset) OVER (PARTITION BY patientunitstayid ORDER BY infusionoffset, sedative_class, source_ctid) AS prev_offset
    FROM positive
),
grouped AS (
    SELECT
        *,
        (prev_offset IS NULL OR infusionoffset - prev_offset > 360) AS new_episode_flag,
        SUM(CASE WHEN prev_offset IS NULL OR infusionoffset - prev_offset > 360 THEN 1 ELSE 0 END)
            OVER (PARTITION BY patientunitstayid ORDER BY infusionoffset, sedative_class, source_ctid ROWS UNBOUNDED PRECEDING) AS episode_id
    FROM ordered
)
SELECT
    patientunitstayid,
    MIN(infusionoffset) AS startoffset,
    LEAST(MAX(infusionoffset) + 60, (:max_hour + 1) * 60) AS stopoffset,
    COUNT(*) AS sedative_event_count,
    MAX(infusionoffset - prev_offset) FILTER (WHERE prev_offset IS NOT NULL AND NOT new_episode_flag) AS brain_sedation_max_gap_min,
    STRING_AGG(DISTINCT sedative_class, ',' ORDER BY sedative_class) AS brain_sedation_drug_classes,
    'infusiondrug_pseudo_episode_gap_360min_stop_last_plus_60min'::text AS brain_sedation_interval_method
FROM grouped
GROUP BY patientunitstayid, episode_id
HAVING LEAST(MAX(infusionoffset) + 60, (:max_hour + 1) * 60) > MIN(infusionoffset);

CREATE INDEX ON tmp_sofa2_brain_sedation_intervals(patientunitstayid, startoffset, stopoffset);

CREATE TEMP TABLE tmp_sofa2_brain_gcs_events AS
WITH parts AS (
    SELECT
        p.patientunitstayid,
        p.physicalexamoffset,
        CASE WHEN p.physicalexamoffset = 0 THEN 0 ELSE GREATEST(CEIL(p.physicalexamoffset / 60.0)::int - 1, 0) END AS hr,
        MAX(p.physicalexamvalue::int) FILTER (
            WHERE p.physicalexampath LIKE '%/GCS/Eyes Score/%'
              AND p.physicalexamvalue ~ '^[0-9]+$'
              AND p.physicalexamvalue::int BETWEEN 1 AND 4
        ) AS eyes,
        MAX(p.physicalexamvalue::int) FILTER (
            WHERE p.physicalexampath LIKE '%/GCS/Verbal Score/%'
              AND p.physicalexamvalue ~ '^[0-9]+$'
              AND p.physicalexamvalue::int BETWEEN 1 AND 5
        ) AS verbal,
        MAX(p.physicalexamvalue::int) FILTER (
            WHERE p.physicalexampath LIKE '%/GCS/Motor Score/%'
              AND p.physicalexamvalue ~ '^[0-9]+$'
              AND p.physicalexamvalue::int BETWEEN 1 AND 6
        ) AS motor,
        MAX(p.physicalexamvalue::int) FILTER (
            WHERE p.physicalexampath ~ '/GCS/[0-9]+$'
              AND p.physicalexamvalue ~ '^[0-9]+$'
              AND p.physicalexamvalue::int BETWEEN 3 AND 15
        ) AS direct_total,
        BOOL_OR(lower(concat_ws('|', p.physicalexampath, p.physicalexamvalue, p.physicalexamtext)) LIKE '%unable to score due to meds%') AS brain_gcs_unable_due_meds_flag,
        BOOL_OR(lower(concat_ws('|', p.physicalexampath, p.physicalexamvalue, p.physicalexamtext)) LIKE '%estimated due to meds%') AS brain_gcs_estimated_due_meds_flag,
        BOOL_OR(lower(concat_ws('|', p.physicalexampath, p.physicalexamvalue, p.physicalexamtext)) LIKE '%sedated%') AS brain_gcs_loc_sedated_text_flag
    FROM :"source_schema".physicalexam p
    WHERE p.physicalexamoffset BETWEEN 0 AND (:max_hour + 1) * 60
      AND p.physicalexampath LIKE '%/GCS/%'
    GROUP BY p.patientunitstayid, p.physicalexamoffset
),
selected AS (
    SELECT
        *,
        (eyes IS NOT NULL AND verbal IS NOT NULL AND motor IS NOT NULL) AS brain_gcs_complete_domains_flag,
        (NOT (eyes IS NOT NULL AND verbal IS NOT NULL AND motor IS NOT NULL) AND direct_total IS NOT NULL) AS brain_gcs_direct_total_fallback_flag,
        (NOT (eyes IS NOT NULL AND verbal IS NOT NULL AND motor IS NOT NULL) AND direct_total IS NULL AND motor IS NOT NULL) AS brain_gcs_motor_fallback_flag,
        CASE
            WHEN eyes IS NOT NULL AND verbal IS NOT NULL AND motor IS NOT NULL THEN eyes + verbal + motor
            WHEN direct_total IS NOT NULL THEN direct_total
            ELSE NULL
        END AS brain_gcs_total,
        CASE
            WHEN eyes IS NOT NULL AND verbal IS NOT NULL AND motor IS NOT NULL THEN 'physicalexam_complete_domains'
            WHEN direct_total IS NOT NULL THEN 'physicalexam_direct_total_fallback'
            WHEN motor IS NOT NULL THEN 'physicalexam_motor_fallback'
            ELSE NULL
        END AS brain_score_gcs_source
    FROM parts
),
scored AS (
    SELECT
        *,
        CASE
            WHEN brain_gcs_complete_domains_flag OR brain_gcs_direct_total_fallback_flag THEN
                CASE
                    WHEN brain_gcs_total = 15 THEN 0
                    WHEN brain_gcs_total BETWEEN 13 AND 14 THEN 1
                    WHEN brain_gcs_total BETWEEN 9 AND 12 THEN 2
                    WHEN brain_gcs_total BETWEEN 6 AND 8 THEN 3
                    WHEN brain_gcs_total BETWEEN 3 AND 5 THEN 4
                    ELSE NULL
                END
            WHEN brain_gcs_motor_fallback_flag THEN
                CASE
                    WHEN motor = 6 THEN 0
                    WHEN motor = 5 THEN 1
                    WHEN motor = 4 THEN 2
                    WHEN motor = 3 THEN 3
                    WHEN motor <= 2 THEN 4
                    ELSE NULL
                END
            ELSE NULL
        END AS brain_observed_gcs_score
    FROM selected
)
SELECT
    s.*,
    COALESCE(BOOL_OR(si.patientunitstayid IS NOT NULL), FALSE) AS brain_gcs_event_inside_sedative_infusion,
    (
        COALESCE(BOOL_OR(si.patientunitstayid IS NOT NULL), FALSE)
        OR s.brain_gcs_unable_due_meds_flag
    ) AS brain_gcs_event_sedated_or_unable
FROM scored s
LEFT JOIN tmp_sofa2_brain_sedation_intervals si
  ON si.patientunitstayid = s.patientunitstayid
 AND s.physicalexamoffset >= si.startoffset
 AND s.physicalexamoffset <= si.stopoffset
GROUP BY
    s.patientunitstayid,
    s.physicalexamoffset,
    s.hr,
    s.eyes,
    s.verbal,
    s.motor,
    s.direct_total,
    s.brain_gcs_unable_due_meds_flag,
    s.brain_gcs_estimated_due_meds_flag,
    s.brain_gcs_loc_sedated_text_flag,
    s.brain_gcs_complete_domains_flag,
    s.brain_gcs_direct_total_fallback_flag,
    s.brain_gcs_motor_fallback_flag,
    s.brain_gcs_total,
    s.brain_score_gcs_source,
    s.brain_observed_gcs_score;

CREATE INDEX ON tmp_sofa2_brain_gcs_events(patientunitstayid, physicalexamoffset);
CREATE INDEX ON tmp_sofa2_brain_gcs_events(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_brain_sedation_hourly AS
SELECT
    g.patientunitstayid,
    g.hr,
    COALESCE(BOOL_OR(si.patientunitstayid IS NOT NULL), FALSE) AS brain_sedative_infusion_active,
    STRING_AGG(DISTINCT si.brain_sedation_drug_classes, ',' ORDER BY si.brain_sedation_drug_classes)
        FILTER (WHERE si.brain_sedation_drug_classes IS NOT NULL) AS brain_sedation_source,
    STRING_AGG(DISTINCT si.brain_sedation_interval_method, ',' ORDER BY si.brain_sedation_interval_method)
        FILTER (WHERE si.brain_sedation_interval_method IS NOT NULL) AS brain_sedation_interval_method,
    MAX(si.brain_sedation_max_gap_min) AS brain_sedation_max_gap_min
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN tmp_sofa2_brain_sedation_intervals si
  ON si.patientunitstayid = g.patientunitstayid
 AND si.startoffset < g.hour_endoffset
 AND si.stopoffset > g.hour_startoffset
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_brain_sedation_hourly(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_brain_gcs_hourly_flags AS
SELECT
    patientunitstayid,
    hr,
    BOOL_OR(brain_gcs_unable_due_meds_flag) AS brain_gcs_unable_due_meds_hour_flag,
    BOOL_OR(brain_gcs_estimated_due_meds_flag) AS brain_gcs_estimated_due_meds_hour_flag,
    BOOL_OR(brain_gcs_loc_sedated_text_flag) AS brain_gcs_loc_sedated_text_hour_flag
FROM tmp_sofa2_brain_gcs_events
GROUP BY patientunitstayid, hr;

CREATE UNIQUE INDEX ON tmp_sofa2_brain_gcs_hourly_flags(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_brain_delirium_med_hourly AS
WITH orders AS (
    SELECT
        m.patientunitstayid,
        COALESCE(m.drugstartoffset, m.drugorderoffset) AS startoffset,
        GREATEST(
            COALESCE(m.drugstopoffset, COALESCE(m.drugstartoffset, m.drugorderoffset) + 1440),
            COALESCE(m.drugstartoffset, m.drugorderoffset)
        ) AS stopoffset,
        lower(m.drugname) AS drugname_lower,
        lower(COALESCE(m.prn, '')) = 'yes' AS prn_flag
    FROM :"source_schema".medication m
    WHERE COALESCE(m.drugstartoffset, m.drugorderoffset) IS NOT NULL
      AND COALESCE(m.drugstartoffset, m.drugorderoffset) BETWEEN 0 AND (:max_hour + 1) * 60
      AND lower(COALESCE(m.drugordercancelled, 'no')) <> 'yes'
      AND lower(COALESCE(m.routeadmin, '')) NOT LIKE '%topical%'
      AND lower(m.drugname) ~ '(haloperidol|quetiapine|seroquel|olanzapine|zyprexa|risperidone|risperdal|ziprasidone|geodon|clozapine|aripiprazole|abilify)'
)
SELECT
    g.patientunitstayid,
    g.hr,
    COALESCE(BOOL_OR(o.patientunitstayid IS NOT NULL), FALSE) AS brain_delirium_med_on,
    CASE
        WHEN COALESCE(BOOL_OR(o.patientunitstayid IS NOT NULL), FALSE) THEN 'medication_antipsychotic_order_window'::text
        ELSE NULL
    END AS brain_delirium_med_source,
    COALESCE(BOOL_OR(o.prn_flag), FALSE) AS brain_delirium_med_prn_flag,
    (
        COALESCE(BOOL_OR(o.prn_flag), FALSE)
        AND NOT COALESCE(BOOL_OR(NOT o.prn_flag), FALSE)
    ) AS brain_delirium_med_prn_only_flag,
    COALESCE(BOOL_OR(NOT o.prn_flag), FALSE) AS brain_delirium_med_nonprn_only_sensitivity
FROM :"target_schema".sofa2_hourly_grid g
LEFT JOIN orders o
  ON o.patientunitstayid = g.patientunitstayid
 AND o.startoffset <= g.hour_startoffset
 AND o.stopoffset >= g.hour_startoffset
GROUP BY g.patientunitstayid, g.hr;

CREATE UNIQUE INDEX ON tmp_sofa2_brain_delirium_med_hourly(patientunitstayid, hr);

CREATE TEMP TABLE tmp_sofa2_brain_admissiondrug_antipsychotic AS
SELECT DISTINCT patientunitstayid
FROM :"source_schema".admissiondrug
WHERE lower(drugname) ~ '(haloperidol|quetiapine|seroquel|olanzapine|zyprexa|risperidone|risperdal|ziprasidone|geodon|clozapine|aripiprazole|abilify)';

CREATE UNIQUE INDEX ON tmp_sofa2_brain_admissiondrug_antipsychotic(patientunitstayid);

CREATE TABLE :"target_schema".sofa2_stage_brain_raw AS
WITH selected AS (
    SELECT
        g.patientunitstayid,
        g.hr,
        g.hour_startoffset,
        g.hour_endoffset,
        sh.brain_sedative_infusion_active,
        sh.brain_sedation_source,
        sh.brain_sedation_interval_method,
        sh.brain_sedation_max_gap_min,
        COALESCE(gh.brain_gcs_unable_due_meds_hour_flag, FALSE) AS brain_gcs_unable_due_meds_hour_flag,
        COALESCE(gh.brain_gcs_estimated_due_meds_hour_flag, FALSE) AS brain_gcs_estimated_due_meds_hour_flag,
        COALESCE(gh.brain_gcs_loc_sedated_text_hour_flag, FALSE) AS brain_gcs_loc_sedated_text_hour_flag,
        dm.brain_delirium_med_on,
        dm.brain_delirium_med_source,
        dm.brain_delirium_med_prn_flag,
        dm.brain_delirium_med_prn_only_flag,
        dm.brain_delirium_med_nonprn_only_sensitivity,
        (ad.patientunitstayid IS NOT NULL AND g.hr BETWEEN 0 AND 23) AS brain_delirium_med_admissiondrug_sensitivity_flag,
        any_gcs.brain_observed_gcs_score AS brain_observed_gcs_score_current_or_prior,
        any_gcs.brain_score_gcs_source AS brain_observed_gcs_source_current_or_prior,
        any_gcs.brain_gcs_total AS brain_observed_gcs_total_current_or_prior,
        any_gcs.motor AS brain_observed_gcs_motor_current_or_prior,
        any_gcs.physicalexamoffset AS brain_observed_gcs_offset_current_or_prior,
        valid_gcs.brain_observed_gcs_score AS valid_gcs_score,
        valid_gcs.brain_score_gcs_source AS valid_gcs_source,
        valid_gcs.brain_gcs_total AS valid_gcs_total,
        valid_gcs.motor AS valid_gcs_motor,
        valid_gcs.physicalexamoffset AS valid_gcs_offset,
        valid_gcs.brain_gcs_complete_domains_flag AS valid_gcs_complete_domains_flag,
        valid_gcs.brain_gcs_direct_total_fallback_flag AS valid_gcs_direct_total_fallback_flag,
        valid_gcs.brain_gcs_motor_fallback_flag AS valid_gcs_motor_fallback_flag
    FROM :"target_schema".sofa2_hourly_grid g
    LEFT JOIN tmp_sofa2_brain_sedation_hourly sh USING (patientunitstayid, hr)
    LEFT JOIN tmp_sofa2_brain_gcs_hourly_flags gh USING (patientunitstayid, hr)
    LEFT JOIN tmp_sofa2_brain_delirium_med_hourly dm USING (patientunitstayid, hr)
    LEFT JOIN tmp_sofa2_brain_admissiondrug_antipsychotic ad USING (patientunitstayid)
    LEFT JOIN LATERAL (
        SELECT e.*
        FROM tmp_sofa2_brain_gcs_events e
        WHERE e.patientunitstayid = g.patientunitstayid
          AND e.physicalexamoffset <= g.hour_endoffset
          AND e.brain_observed_gcs_score IS NOT NULL
        ORDER BY e.physicalexamoffset DESC, e.brain_observed_gcs_score DESC
        LIMIT 1
    ) any_gcs ON true
    LEFT JOIN LATERAL (
        SELECT e.*
        FROM tmp_sofa2_brain_gcs_events e
        WHERE e.patientunitstayid = g.patientunitstayid
          AND e.physicalexamoffset <= g.hour_endoffset
          AND e.brain_observed_gcs_score IS NOT NULL
          AND NOT e.brain_gcs_event_sedated_or_unable
        ORDER BY e.physicalexamoffset DESC, e.brain_observed_gcs_score DESC
        LIMIT 1
    ) valid_gcs ON true
),
base AS (
    SELECT
        *,
        (
            brain_sedative_infusion_active
            OR brain_gcs_unable_due_meds_hour_flag
        ) AS brain_is_sedated,
        CASE
            WHEN valid_gcs_score IS NOT NULL THEN valid_gcs_score
            WHEN brain_sedative_infusion_active OR brain_gcs_unable_due_meds_hour_flag THEN 0
            ELSE NULL
        END AS brain_score_gcs_raw,
        CASE
            WHEN valid_gcs_score IS NOT NULL THEN valid_gcs_source
            WHEN brain_sedative_infusion_active OR brain_gcs_unable_due_meds_hour_flag THEN 'sedated_previous_gcs_unknown_score0'
            ELSE NULL
        END AS brain_score_gcs_source,
        CASE
            WHEN valid_gcs_score IS NOT NULL THEN valid_gcs_total
            ELSE NULL
        END AS brain_gcs_total,
        CASE
            WHEN valid_gcs_score IS NOT NULL THEN valid_gcs_motor
            ELSE NULL
        END AS brain_gcs_motor,
        CASE
            WHEN valid_gcs_score IS NOT NULL THEN valid_gcs_offset
            ELSE NULL
        END AS brain_gcs_offset,
        COALESCE(valid_gcs_complete_domains_flag, FALSE) AS brain_gcs_complete_domains_flag,
        COALESCE(valid_gcs_direct_total_fallback_flag, FALSE) AS brain_gcs_direct_total_fallback_flag,
        COALESCE(valid_gcs_motor_fallback_flag, FALSE) AS brain_gcs_motor_fallback_flag,
        FALSE AS brain_gcs_apache_day1_fallback_flag
    FROM selected
)
SELECT
    *,
    (
        brain_is_sedated
        AND valid_gcs_score IS NOT NULL
    ) AS brain_sedation_locf_used,
    (
        brain_is_sedated
        AND valid_gcs_score IS NULL
    ) AS brain_sedation_previous_gcs_missing,
    CASE
        WHEN brain_score_gcs_raw = 0 AND brain_delirium_med_on THEN 1
        ELSE brain_score_gcs_raw
    END AS brain_final_raw_hourly_score,
    CASE
        WHEN brain_score_gcs_raw = 0 AND brain_delirium_med_nonprn_only_sensitivity THEN 1
        ELSE brain_score_gcs_raw
    END AS brain_final_raw_hourly_nonprn_sensitivity
FROM base;

ALTER TABLE :"target_schema".sofa2_stage_brain_raw
    ADD PRIMARY KEY (patientunitstayid, hr);

CREATE INDEX sofa2_stage_brain_raw_patient_idx
    ON :"target_schema".sofa2_stage_brain_raw(patientunitstayid);

COMMENT ON TABLE :"target_schema".sofa2_stage_brain_raw IS
    'SOFA-2 brain/CNS hourly raw score inputs: physicalexam GCS hierarchy, sedative-infusion LOCF, and delirium medication 0-to-1 lift.';
