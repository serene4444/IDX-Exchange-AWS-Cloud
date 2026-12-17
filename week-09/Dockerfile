FROM python:3.12-slim

WORKDIR /app

# Dependencies first, in their own layer: Docker caches it and only reinstalls
# when requirements.txt changes, not on every app.py edit.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Destination is "./" not "." -- with 2+ source files, COPY needs a directory target.
COPY app.py rets_property_sample.csv ./

# Unbuffered output, so log lines reach CloudWatch right away.
ENV PYTHONUNBUFFERED=1

EXPOSE 8080
CMD ["python3", "app.py"]