"""Generate a native Superset dashboard import archive from the seminar SQL."""

import json
import os
import sys
from pathlib import Path
from urllib.parse import quote
from uuid import NAMESPACE_URL, uuid5
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

TITLE = "user_asskogoreva"
VERSION = "1.0.0"
ROOT = Path(__file__).resolve().parent


def asset_id(name):
    return str(uuid5(NAMESPACE_URL, f"https://github.com/lavand0/data_platforms_homework/hw-7/{name}"))


def write_asset(bundle, filename, content):
    # JSON is a subset of YAML. A fixed ZIP timestamp makes the export reproducible.
    entry = ZipInfo(f"{TITLE}/{filename}.yaml")
    bundle.writestr(entry, json.dumps(content, ensure_ascii=False, indent=2), ZIP_DEFLATED)


def chart_rows():
    kpis = []
    for key, title, metric, number_format in (
        ("trips", "Total trips", "trips", ",d"),
        ("revenue", "Total revenue · USD", "revenue", "$,.2f"),
        ("average", "Average fare · USD", "avg_fare", "$,.2f"),
    ):
        kpis.append((key, title, "big_number_total", {
            "metric": metric,
            "header_font_size": 0.4,
            "show_metric_name": False,
            "y_axis_format": number_format,
        }, 4, 17))

    axes = {
        "metrics": ["trips"],
        "groupby": [],
        "row_limit": 100,
        "color_scheme": "supersetColors",
        "show_legend": False,
        "rich_tooltip": True,
        "y_axis_format": ",d",
    }
    daily = ("daily", "Trips by date", "echarts_timeseries_bar", {
        **axes, "x_axis": "pickup_date", "x_axis_sort_asc": True,
    }, 6, 42)
    hourly = ("hourly", "Trips by pickup hour", "echarts_timeseries_line", {
        **axes, "x_axis": "pickup_hour", "x_axis_sort_asc": True, "show_value": False,
    }, 6, 42)
    borough = ("borough", "Trips by borough", "pie", {
        "groupby": ["borough"], "metric": "trips", "row_limit": 20,
        "sort_by_metric": True, "donut": True, "innerRadius": 45,
        "show_labels": True, "label_type": "key_percent", "show_legend": False,
        "color_scheme": "supersetColors", "number_format": ",d",
    }, 4, 53)
    zones = ("zones", "Top 10 pickup zones", "echarts_timeseries_bar", {
        **axes, "x_axis": "pickup_zone", "row_limit": 10, "order_desc": True,
        "timeseries_limit_metric": "trips", "orientation": "horizontal",
        "x_axis_sort": "trips", "x_axis_sort_asc": True, "truncateXAxis": False,
    }, 8, 53)
    return (kpis, (daily, hourly), (borough, zones))


def build(target):
    host = os.environ.get("PGHOST", "team-05-nn")
    port = os.environ.get("PGPORT", "5432")
    user = quote(os.environ.get("PGUSER", "team17"), safe="")
    database = os.environ.get("PGDATABASE", "idp")
    database_uuid = asset_id("database")
    dataset_uuid = asset_id("dataset")
    rows = chart_rows()
    position = {
        "DASHBOARD_VERSION_KEY": "v2",
        "ROOT_ID": {"id": "ROOT_ID", "type": "ROOT", "children": ["GRID_ID"]},
        "GRID_ID": {"id": "GRID_ID", "type": "GRID", "parents": ["ROOT_ID"], "children": []},
        "HEADER_ID": {"id": "HEADER_ID", "type": "HEADER", "meta": {"text": TITLE}},
    }

    with ZipFile(target, "w") as bundle:
        write_asset(bundle, "metadata", {"version": VERSION, "type": "Dashboard"})
        write_asset(bundle, "databases/Cloudberry", {
            "database_name": "Cloudberry HW6 · asskogoreva",
            "sqlalchemy_uri": f"postgresql+psycopg2://{user}@{host}:{port}/{quote(database, safe='')}",
            "expose_in_sqllab": False,
            "allow_file_upload": False,
            "allow_ctas": False,
            "allow_cvas": False,
            "allow_dml": False,
            "extra": {"allows_virtual_table_explore": True},
            "uuid": database_uuid,
            "version": VERSION,
        })
        columns = {
            "pickup_date": "TEXT", "pickup_hour": "INTEGER",
            "borough": "TEXT", "pickup_zone": "TEXT", "fare_usd": "NUMERIC",
        }
        metrics = (
            ("trips", "Trips", "COUNT(*)"),
            ("revenue", "Revenue (USD)", "SUM(fare_usd)"),
            ("avg_fare", "Average fare (USD)", "AVG(fare_usd)"),
        )
        write_asset(bundle, "datasets/Cloudberry/January_taxi", {
            "table_name": "asskogoreva_taxi_january_2024",
            "schema": "team17",
            "catalog": database,
            "sql": (ROOT / "sql/dataset.sql").read_text().strip(),
            "uuid": dataset_uuid,
            "database_uuid": database_uuid,
            "version": VERSION,
            "columns": [
                {"column_name": name, "type": data_type, "is_active": True,
                 "groupby": name != "fare_usd", "filterable": True}
                for name, data_type in columns.items()
            ],
            "metrics": [
                {"metric_name": name, "verbose_name": label, "expression": expression}
                for name, label, expression in metrics
            ],
        })

        chart_id = 0
        for row_number, row in enumerate(rows, start=1):
            row_id = f"ROW-{row_number}"
            position["GRID_ID"]["children"].append(row_id)
            position[row_id] = {
                "id": row_id, "type": "ROW", "parents": ["ROOT_ID", "GRID_ID"],
                "children": [], "meta": {"background": "BACKGROUND_TRANSPARENT"},
            }
            for key, title, viz_type, params, width, height in row:
                chart_id += 1
                chart_uuid = asset_id(key)
                component_id = f"CHART-{key}"
                position[row_id]["children"].append(component_id)
                position[component_id] = {
                    "id": component_id, "type": "CHART", "children": [],
                    "parents": ["ROOT_ID", "GRID_ID", row_id],
                    "meta": {"chartId": chart_id, "uuid": chart_uuid, "sliceName": title,
                             "width": width, "height": height},
                }
                write_asset(bundle, f"charts/{key}", {
                    "slice_name": title, "viz_type": viz_type,
                    "params": {"datasource": "1__table", "viz_type": viz_type,
                               "adhoc_filters": [], **params},
                    "uuid": chart_uuid, "dataset_uuid": dataset_uuid, "version": VERSION,
                })

        write_asset(bundle, f"dashboards/{TITLE}", {
            "dashboard_title": TITLE, "slug": TITLE, "published": True,
            "description": "NYC taxi · January 2024 · January records from the HW6 sample",
            "uuid": asset_id("dashboard"), "position": position, "version": VERSION,
            "metadata": {"native_filter_configuration": [], "cross_filters_enabled": False},
        })


if __name__ == "__main__":
    build(Path(sys.argv[1]))
