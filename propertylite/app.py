import csv
import os
from decimal import Decimal

from flask import Flask, jsonify, request

app = Flask(__name__)
VERSION = "2.0"

# Week 12: in production the data lives in RDS MySQL. DB_HOST is set by the ECS task
# definition, and DB_PASSWORD is injected from Secrets Manager at task start (never in code).
# Without DB_HOST (local dev, Weeks 0-11) the app still reads the bundled sample CSV.
DB_HOST = os.environ.get("DB_HOST")
DATA_PATH = os.environ.get("PROPERTY_DATA_PATH", "rets_property_sample.csv")
RDS_CA = os.environ.get("DB_SSL_CA", "/app/rds-ca.pem")
COLUMNS = "L_ListingID, L_City, L_Keyword2, LM_Dec_3, LM_Int2_3, L_SystemPrice, L_Status"


def db_connect():
    import pymysql  # only needed in production

    return pymysql.connect(
        host=DB_HOST,
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"],
        database=os.environ.get("DB_NAME", "propertylite"),
        cursorclass=pymysql.cursors.DictCursor,
        connect_timeout=5,
        # TLS to RDS, verifying the server certificate against the RDS CA bundle.
        ssl_ca=RDS_CA,
        ssl_verify_cert=True,
        ssl_verify_identity=True,
    )


def query(sql, params=()):
    with db_connect() as conn, conn.cursor() as cur:
        cur.execute(sql, params)
        rows = cur.fetchall()
    # DECIMAL baths come back as Decimal; return plain numbers in JSON.
    return [{k: float(v) if isinstance(v, Decimal) else v for k, v in r.items()} for r in rows]


def load_properties():
    """Local-dev fallback only: the sample CSV bundled in the image."""
    with open(DATA_PATH, newline="") as f:
        return list(csv.DictReader(f))


@app.route("/health")
def health():
    # Deliberately doesn't touch the database: a DB blip shouldn't make the ALB
    # kill every healthy task. Bad DB access shows up as 5xx on the real routes.
    return jsonify(status="ok", version=VERSION)


@app.route("/properties")
def list_properties():
    city = request.args.get("city")
    if DB_HOST:
        if city:
            rows = query(f"SELECT {COLUMNS} FROM propertiez WHERE L_City = %s LIMIT 50", (city,))  # DELIBERATE BUG: blue/green rollback test
        else:
            rows = query(f"SELECT {COLUMNS} FROM properties LIMIT 50")
        return jsonify(rows)
    rows = load_properties()
    if city:
        rows = [r for r in rows if r.get("L_City", "").lower() == city.lower()]
    return jsonify(rows[:50])


@app.route("/properties/<listing_id>")
def get_property(listing_id):
    if DB_HOST:
        rows = query(f"SELECT {COLUMNS} FROM properties WHERE L_ListingID = %s", (listing_id,))
        match = rows[0] if rows else None
    else:
        match = next((r for r in load_properties() if r.get("L_ListingID") == listing_id), None)
    if not match:
        return jsonify(error="not found"), 404
    return jsonify(match)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
