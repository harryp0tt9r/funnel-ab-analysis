let
    Book = Excel.CurrentWorkbook(),
    Funnel = Table.TransformColumnTypes(Book{[Name="FunnelInput"]}[Content],
        {{"step", type text}, {"reached", Int64.Type}}),
    Groups = Table.TransformColumnTypes(Book{[Name="ExperimentInput"]}[Content],
        {{"variant", type text}, {"eligible", Int64.Type}, {"registered_7d", Int64.Type}}),
    Expected = Table.TransformColumnTypes(Book{[Name="SqlReference"]}[Content],
        {{"metric", type text}, {"sql_value", type number}}),
    Visits = Funnel{[step="visit"]}[reached],
    Opens = Funnel{[step="form_open"]}[reached],
    Registrations = Funnel{[step="registration"]}[reached],
    Rate = (variant as text) as number =>
        let Row = Groups{[variant=variant]} in Row[registered_7d] / Row[eligible],
    Calculated = #table(type table [metric = text, excel_value = number], {
        {"Визит → форма, %", 100 * Opens / Visits},
        {"Отток после открытия, %", 100 * (Opens - Registrations) / Opens},
        {"Разница B − A, п. п.", 100 * (Rate("B") - Rate("A"))}
    }),
    Joined = Table.NestedJoin(Calculated, {"metric"}, Expected, {"metric"}, "sql", JoinKind.LeftOuter),
    Expanded = Table.ExpandTableColumn(Joined, "sql", {"sql_value"}),
    Checked = Table.AddColumn(Expanded, "status", each
        if [sql_value] = null then "Нет значения в SQL"
        else if Number.Abs([excel_value] - [sql_value]) < 0.000002 then "Совпало"
        else "Расхождение", type text)
in
    Checked
