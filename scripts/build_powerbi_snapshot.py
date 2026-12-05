import argparse
import csv
from decimal import Decimal
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFINITION = ROOT / "reports/power-bi/Registration.SemanticModel/definition"
PERCENT = "0.00%"
INTEGER = "#,0"
EFFECT = '+0.00" п. п.";-0.00" п. п.";0.00" п. п."'
STEPS = {"view": "Просмотр товара", "addtocart": "Добавление в корзину", "transaction": "Покупка"}
VARIANTS = {"A": "A · Исходная", "B": "B · Упрощённая"}
M_TYPES = {"string": "text", "int64": "Int64.Type", "double": "number"}


def read_csv(source, name):
    with (source / name).open(newline="", encoding="utf-8") as file:
        return list(csv.DictReader(file))


def m_value(value):
    if isinstance(value, str):
        return '"' + value.replace('"', '""') + '"'
    if value is None:
        return "null"
    return str(value)


def write_table(name, columns, rows, measures):
    if not rows or any(len(row) != len(columns) for row in rows):
        raise ValueError(f"Некорректный снимок таблицы {name}")

    lines = [f"table '{name}'"]
    for label, source, kind, fmt, sort_by in columns:
        lines += [
            "",
            f"\tcolumn '{label}'",
            f"\t\tdataType: {kind}",
            "\t\tsummarizeBy: none",
            f"\t\tsourceColumn: {source}",
        ]
        if fmt:
            lines.append(f"\t\tformatString: {fmt}")
        if sort_by:
            lines.append(f"\t\tsortByColumn: '{sort_by}'")

    for label, dax, fmt in measures:
        lines += ["", f"\tmeasure '{label}' = {dax}"]
        if fmt:
            lines.append(f"\t\tformatString: {fmt}")

    column_types = ", ".join(f"{source} = {M_TYPES[kind]}" for _, source, kind, _, _ in columns)
    m_rows = ",\n".join(
        "\t\t\t\t\t{" + ", ".join(map(m_value, row)) + "}" for row in rows
    )
    lines += [
        "",
        f"\tpartition '{name}' = m",
        "\t\tmode: import",
        "\t\tsource =",
        "\t\t\t#table(",
        f"\t\t\t\ttype table [{column_types}],",
        "\t\t\t\t{",
        m_rows,
        "\t\t\t\t})",
    ]
    (DEFINITION / "tables" / f"{name}.tmdl").write_text("\n".join(lines) + "\n", encoding="utf-8")


def optional_decimal(value):
    return Decimal(value) if value else None


def main(source, funnel_source):
    funnel = sorted(read_csv(funnel_source, "retail_funnel.csv"), key=lambda row: int(row["step_order"]))
    groups = sorted(read_csv(source, "ab_groups.csv"), key=lambda row: row["variant"])
    effect, = read_csv(source, "ab_effect.csv")
    if [row["step"] for row in funnel] != list(STEPS) or [row["variant"] for row in groups] != list(VARIANTS):
        raise ValueError("Ожидались три этапа покупок Retailrocket и две группы симуляции A/B")

    (DEFINITION / "tables").mkdir(parents=True, exist_ok=True)
    write_table(
        "Воронка",
        [
            ("Шаг", "stage", "string", None, "Порядок"),
            ("Порядок", "step_order", "int64", None, None),
            ("Посетители", "reached", "int64", INTEGER, None),
            ("Конверсия от предыдущего шага", "step_conversion", "double", PERCENT, None),
            ("Сквозная конверсия", "visit_conversion", "double", PERCENT, None),
        ],
        [
            (
                STEPS[row["step"]],
                int(row["step_order"]),
                int(row["reached"]),
                optional_decimal(row["step_conversion"]),
                Decimal(row["visit_conversion"]),
            )
            for row in funnel
        ],
        [
            ("Дошли до этапа", "MAX('Воронка'[Посетители])", INTEGER),
            ("Конверсия от предыдущего", "MAX('Воронка'[Конверсия от предыдущего шага])", PERCENT),
            ("Конверсия от просмотра", "MAX('Воронка'[Сквозная конверсия])", PERCENT),
            (
                "Посмотрели товар",
                "CALCULATE(MAX('Воронка'[Посетители]), FILTER(ALL('Воронка'), 'Воронка'[Порядок] = 1))",
                INTEGER,
            ),
            (
                "Просмотр → корзина",
                "CALCULATE(MAX('Воронка'[Сквозная конверсия]), FILTER(ALL('Воронка'), 'Воронка'[Порядок] = 2))",
                PERCENT,
            ),
            (
                "Корзина → покупка",
                "CALCULATE(MAX('Воронка'[Конверсия от предыдущего шага]), FILTER(ALL('Воронка'), 'Воронка'[Порядок] = 3))",
                PERCENT,
            ),
            (
                "Просмотр → покупка",
                "CALCULATE(MAX('Воронка'[Сквозная конверсия]), FILTER(ALL('Воронка'), 'Воронка'[Порядок] = 3))",
                PERCENT,
            ),
        ],
    )
    write_table(
        "Эксперимент",
        [
            ("Вариант", "variant", "string", None, None),
            ("Полное окно", "eligible", "int64", INTEGER, None),
            ("Регистрации", "registered", "int64", INTEGER, None),
        ],
        [(VARIANTS[row["variant"]], int(row["eligible"]), int(row["registered_7d"])) for row in groups],
        [
            ("Семидневная конверсия", "DIVIDE(SUM('Эксперимент'[Регистрации]), SUM('Эксперимент'[Полное окно]))", PERCENT),
            ("Участники A/B", "SUM('Эксперимент'[Полное окно])", INTEGER),
            ("Регистрации за 7 дней", "SUM('Эксперимент'[Регистрации])", INTEGER),
        ],
    )
    write_table(
        "Эффект",
        [
            ("Разница", "difference_pp", "double", EFFECT, None),
            ("Нижняя граница", "ci95_low_pp", "double", None, None),
            ("Верхняя граница", "ci95_high_pp", "double", None, None),
        ],
        [tuple(Decimal(effect[key]) for key in ("difference_pp", "ci95_low_pp", "ci95_high_pp"))],
        [
            ("Эффект B − A", "MAX('Эффект'[Разница])", EFFECT),
            ("95% ДИ, п. п.", 'FORMAT(MAX(\'Эффект\'[Нижняя граница]), "0.00") & " … " & FORMAT(MAX(\'Эффект\'[Верхняя граница]), "0.00")', None),
        ],
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Собрать переносимый снимок данных для Power BI")
    parser.add_argument("--source", type=Path, default=ROOT / "reports", help="Каталог с отчётами CSV")
    parser.add_argument("--funnel-source", type=Path, help="Каталог с отдельной выгрузкой воронки Retailrocket")
    args = parser.parse_args()
    main(args.source, args.funnel_source or args.source)
