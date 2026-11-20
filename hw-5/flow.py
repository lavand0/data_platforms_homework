import os
import re
import shutil
import subprocess
from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory

from prefect import flow, get_run_logger, task


SCALA_JOB = Path(__file__).resolve().parents[1] / "hw-4/spark/sales_etl.scala"
OUTPUT_TABLE = "sales_monthly_prefect"
APP_NAME = "hw5-sales-prefect"


def hadoop_command(home_var, tool, *args):
    executable = Path(os.environ[home_var]) / "bin" / tool
    return ["sudo", "-n", "-u", os.environ["HADOOP_USER"], "-H",
            "--", str(executable), *args]


@task(name="check-hdfs-input", persist_result=False)
def check_hdfs_input(input_uri):
    command = hadoop_command("HADOOP_HOME", "hdfs", "dfs", "-test", "-s", input_uri)
    if subprocess.run(command, cwd="/tmp").returncode:
        raise RuntimeError(f"Файл HDFS недоступен или пуст: {input_uri}")
    get_run_logger().info("Готов входной CSV: %s", input_uri)


@task(name="run-spark-etl", persist_result=False)
def run_spark_etl(input_uri, database, rm_host):
    logger = get_run_logger()
    table = f"{database}.{OUTPUT_TABLE}"
    summary_pattern = re.compile(rf"==> Таблица {re.escape(table)}: (\d+) строк, партиций: (\d+)")
    application_id = None
    summary = None

    # Пользователь hadoop может прочитать файл в /tmp, даже если репозиторий закрыт.
    with TemporaryDirectory(prefix="hw5-spark-", dir="/tmp") as directory:
        stage = Path(directory)
        script = stage / SCALA_JOB.name
        shutil.copyfile(SCALA_JOB, script)
        script.chmod(0o644)
        stage.chmod(0o755)
        yarn_config = ["--conf", f"spark.hadoop.yarn.resourcemanager.hostname={rm_host}"] if rm_host else []
        command = hadoop_command(
            "SPARK_HOME", "spark-shell", "--master", "yarn", "--deploy-mode", "client",
            "--name", APP_NAME,
            *yarn_config,
            "--conf", f"spark.hw4.input={input_uri}",
            "--conf", f"spark.hw4.database={database}",
            "--conf", f"spark.hw4.table={OUTPUT_TABLE}",
            "-i", str(script),
        )
        with subprocess.Popen(
            command, cwd="/tmp", stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, encoding="utf-8", errors="replace",
        ) as process:
            for line in process.stdout:
                logger.info("%s", line.rstrip())
                application = re.search(r"master=yarn, application=(application_\d+_\d+)", line)
                if application:
                    application_id = application[1]
                result = summary_pattern.search(line)
                if result:
                    summary = (int(result[1]), int(result[2]))
            exit_code = process.wait()

    if exit_code or not application_id or not summary or min(summary) <= 0:
        raise RuntimeError(f"Spark ETL не подтвердил запись данных в {table} (код {exit_code})")
    return application_id, summary


@task(name="check-yarn-application", retries=3, retry_delay_seconds=5, persist_result=False)
def check_yarn_application(application_id, rm_host):
    yarn_config = ["-D", f"yarn.resourcemanager.hostname={rm_host}"] if rm_host else []
    status = subprocess.check_output(
        hadoop_command("HADOOP_HOME", "yarn", "application", *yarn_config, "-status", application_id),
        cwd="/tmp", text=True, timeout=30,
    )
    if not re.search(r"^\s*Final-State\s*:\s*SUCCEEDED\s*$", status, re.MULTILINE):
        raise RuntimeError(f"YARN не подтвердил SUCCEEDED для {application_id}:\n{status}")
    get_run_logger().info("YARN: %s SUCCEEDED", application_id)


@task(name="verify-hive-table", persist_result=False)
def verify_hive_table(database, expected):
    table = f"{database}.{OUTPUT_TABLE}"
    jdbc = f"jdbc:hive2://{os.environ['HIVE_HOST']}:{os.environ['HS2_PORT']}/{database}"
    sql = f"""
        SET hive.fetch.task.conversion=more;
        SELECT orders, revenue FROM {table};
        SHOW PARTITIONS {table};
    """
    output = subprocess.check_output(
        hadoop_command(
            "HIVE_HOME", "beeline", "-u", jdbc, "-n", os.environ["HADOOP_USER"],
            "--silent=true", "--showHeader=false", "--outputformat=tsv2", "-e", sql,
        ),
        cwd="/tmp", text=True, timeout=90,
    )
    rows = []
    partitions = set()
    for line in output.splitlines():
        if line.startswith("sale_year="):
            partitions.add(line)
        elif line.strip():
            orders, revenue = line.split("\t")
            rows.append((int(orders), Decimal(revenue)))

    if (len(rows), len(partitions)) != expected:
        raise RuntimeError(
            f"Hive вернул {len(rows)} строк и {len(partitions)} партиций для {table}, "
            f"Spark сообщил {expected[0]} строк и {expected[1]} партиций"
        )

    get_run_logger().info(
        "Hive %s: %s строк, %s партиций, %s заказов, выручка %s",
        table, len(rows), len(partitions),
        sum(orders for orders, _ in rows), sum(revenue for _, revenue in rows),
    )


@flow(name="hw5-sales-on-yarn")
def sales_on_yarn(input_uri, database, rm_host=None):
    check_hdfs_input(input_uri)
    application_id, expected = run_spark_etl(input_uri, database, rm_host)
    check_yarn_application(application_id, rm_host)
    verify_hive_table(database, expected)


if __name__ == "__main__":
    sales_on_yarn(os.environ["HW5_INPUT"], os.environ["HIVE_DB"], os.getenv("HW5_YARN_RM_HOST"))
