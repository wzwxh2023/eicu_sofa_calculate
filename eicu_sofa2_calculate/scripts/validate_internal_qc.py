#!/usr/bin/env python3
"""Validate eICU SOFA-2 rebuild artifacts with read-only SQL assertions."""

from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path


def run_psql(args: argparse.Namespace, sql: str) -> subprocess.CompletedProcess[str]:
    with tempfile.NamedTemporaryFile("w", suffix=".sql", delete=False) as handle:
        handle.write(sql)
        sql_path = Path(handle.name)

    cmd = [
        "psql",
        "-h",
        args.host,
        "-U",
        args.user,
        "-d",
        args.database,
        "-X",
        "-v",
        "ON_ERROR_STOP=1",
        "-v",
        f"target_schema={args.target_schema}",
        "-v",
        f"artifact_version={args.artifact_version}",
        "-f",
        str(sql_path),
    ]
    try:
        return subprocess.run(cmd, text=True, capture_output=True, check=False)
    finally:
        sql_path.unlink(missing_ok=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="172.19.160.1")
    parser.add_argument("--user", default="postgres")
    parser.add_argument("--database", default="eicu")
    parser.add_argument("--target-schema", default="eicu_sofa2_dev_20260617")
    parser.add_argument("--artifact-version", default="20260617_sofa2_rebuild_v1")
    args = parser.parse_args()

    sql = r"""
SELECT :"target_schema".assert_latest_eicu_sofa2(:'artifact_version');

SELECT 1 / ((count(*) = 0)::int) AS assert_no_naked_sofa2_total
FROM information_schema.columns
WHERE table_schema = :'target_schema'
  AND table_name IN ('sofa2_hourly', 'sofa2_first_day')
  AND column_name = 'sofa2_total';

SELECT 1 / ((count(*) = 0)::int) AS assert_hourly_total_range
FROM :"target_schema".sofa2_hourly
WHERE sofa2_total_default NOT BETWEEN 0 AND 24;

SELECT 1 / ((count(*) = 0)::int) AS assert_first_day_total_range
FROM :"target_schema".sofa2_first_day
WHERE sofa2_total_default_first_day NOT BETWEEN 0 AND 24;
"""
    result = run_psql(args, sql)
    if result.returncode != 0:
        sys.stderr.write(result.stdout)
        sys.stderr.write(result.stderr)
        return result.returncode
    sys.stdout.write(result.stdout)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
