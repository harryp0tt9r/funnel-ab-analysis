PYTHON ?= uv run --locked python
PSQL = docker compose exec -T db psql -X -U analyst -d funnel -v ON_ERROR_STOP=1
RETAIL_EVENTS ?= data/raw/retailrocket/events.csv

.PHONY: load
load:
	docker compose up -d --wait
	$(PYTHON) scripts/generate_data.py
	$(PSQL) -f sql/01_schema.sql
	$(PSQL) -f sql/02_load.sql
	mkdir -p build
	$(PSQL) -q -c "\\copy (SELECT * FROM event_quality ORDER BY metric) TO STDOUT WITH CSV HEADER" > build/data_quality.csv
	$(PSQL) -q -c "\\copy (SELECT * FROM rejected_events ORDER BY row_no) TO STDOUT WITH CSV HEADER" > build/rejected_events.csv

.PHONY: funnel
funnel: load
	$(PSQL) -f sql/03_funnel.sql
	$(PSQL) -q -c "\\copy (SELECT * FROM funnel_metrics ORDER BY segment_type, segment, step_order) TO STDOUT WITH CSV HEADER" > build/funnel.csv

.PHONY: ab
ab: funnel
	$(PSQL) -f sql/04_experiment.sql
	$(PSQL) -q -c "\\copy (SELECT * FROM experiment_participants ORDER BY visitor_id) TO STDOUT WITH CSV HEADER" > build/participants.csv
	$(PSQL) -q -c "\\copy (SELECT * FROM experiment_sql_check ORDER BY variant) TO STDOUT WITH CSV HEADER" > build/ab_sql.csv
	$(PYTHON) scripts/run_notebook.py

.DEFAULT_GOAL := all
.PHONY: all
all: ab
	$(PYTHON) scripts/verify_results.py

.PHONY: retail-funnel
retail-funnel:
	@test -r "$(RETAIL_EVENTS)" || { echo "Не найден events.csv Retailrocket. Укажи RETAIL_EVENTS=/путь/events.csv." >&2; exit 1; }
	docker compose up -d --wait
	$(PSQL) -q -f sql/05_retail_funnel.sql < "$(RETAIL_EVENTS)"
	mkdir -p build
	$(PSQL) -q -c "\\copy (SELECT * FROM retailrocket.funnel ORDER BY step_order) TO STDOUT WITH CSV HEADER" > build/retail_funnel.csv
	$(PSQL) -q -c "\\copy (SELECT * FROM retailrocket.data_quality ORDER BY metric) TO STDOUT WITH CSV HEADER" > build/retail_data_quality.csv
	$(PYTHON) scripts/verify_retail_funnel.py "$(RETAIL_EVENTS)" build/retail_funnel.csv build/retail_data_quality.csv
