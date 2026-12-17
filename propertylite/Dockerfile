FROM python:3.12-slim

WORKDIR /app

# Dependencies first, in their own layer: Docker caches it and only reinstalls
# when requirements.txt changes, not on every app.py edit.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Week 12: Amazon RDS CA bundle, so the app can verify the database's TLS certificate.
ADD --chmod=644 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /app/rds-ca.pem

# Destination is "./" not "." -- with 2+ source files, COPY needs a directory target.
# The CSV is only the local-dev fallback; production reads RDS.
COPY app.py seed.py rets_property_sample.csv ./

# Unbuffered output, so log lines reach CloudWatch right away.
ENV PYTHONUNBUFFERED=1

# Week 12: don't run as root inside the container.
RUN useradd --system --uid 10001 app
USER app

EXPOSE 8080
# Week 12: gunicorn instead of Flask's development server (Week 11 Well-Architected gap).
CMD ["gunicorn", "--workers", "2", "--bind", "0.0.0.0:8080", "--access-logfile", "-", "app:app"]
