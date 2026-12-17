"""Week 12: load the PII-free listings CSV from S3 into RDS. Runs as a one-off ECS task
inside the VPC (RDS isn't reachable from the internet), using the same image as the app:

    aws ecs run-task ... --overrides '{"containerOverrides":[{"name":"seed","command":["python","seed.py"]}]}'

Idempotent: re-running reloads the table from scratch.
"""
import csv
import io
import os
import time

import boto3

from app import db_connect

DDL = """
CREATE TABLE IF NOT EXISTS properties (
  L_ListingID   VARCHAR(20)  NOT NULL PRIMARY KEY,
  L_City        VARCHAR(50),
  L_Keyword2    INT,           -- beds
  LM_Dec_3      DECIMAL(4,1),  -- baths
  LM_Int2_3     INT,           -- approx. finished sqft
  L_SystemPrice INT,
  L_Status      VARCHAR(50),
  INDEX idx_city (L_City)      -- /properties?city= is the main search
)"""
INSERT = ("INSERT INTO properties (L_ListingID, L_City, L_Keyword2, LM_Dec_3, LM_Int2_3, "
          "L_SystemPrice, L_Status) VALUES (%s, %s, %s, %s, %s, %s, %s)")
BATCH = 1000


def main():
    t0 = time.time()
    bucket, key = os.environ["SEED_BUCKET"], os.environ["SEED_KEY"]
    body = boto3.client("s3").get_object(Bucket=bucket, Key=key)["Body"].read().decode("utf-8")
    rows = [[v or None for v in (r["L_ListingID"], r["L_City"], r["L_Keyword2"], r["LM_Dec_3"],
                                 r["LM_Int2_3"], r["L_SystemPrice"], r["L_Status"])]
            for r in csv.DictReader(io.StringIO(body))]
    print(f"downloaded s3://{bucket}/{key}: {len(rows)} rows", flush=True)

    with db_connect() as conn, conn.cursor() as cur:
        cur.execute(DDL)
        cur.execute("TRUNCATE TABLE properties")
        for i in range(0, len(rows), BATCH):
            cur.executemany(INSERT, rows[i:i + BATCH])
        conn.commit()
        cur.execute("SELECT COUNT(*) AS n, COUNT(DISTINCT L_City) AS cities FROM properties")
        print(f"loaded: {cur.fetchone()} in {time.time() - t0:.1f}s", flush=True)


if __name__ == "__main__":
    main()
