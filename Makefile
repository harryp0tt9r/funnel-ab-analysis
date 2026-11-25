PYTHON ?= python3
PSQL = docker compose exec -T db psql -X -U analyst -d funnel -v ON_ERROR_STOP=1

.PHONY: load
load:
	docker compose up -d --wait
	$(PYTHON) scripts/generate_data.py
	$(PSQL) -f sql/01_schema.sql
	$(PSQL) -f sql/02_load.sql
	mkdir -p build
	$(PSQL) -q -c "\\copy (SELECT * FROM event_quality ORDER BY metric) TO STDOUT WITH CSV HEADER" > build/data_quality.csv
	$(PSQL) -q -c "\\copy (SELECT * FROM rejected_events ORDER BY row_no) TO STDOUT WITH CSV HEADER" > build/rejected_events.csv
