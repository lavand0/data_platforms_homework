# Prefect и Apache Spark на YARN

Обработка продаж из [hw-4](../hw-4/README.md) выполняется в потоке Prefect. Поток запускает Spark под управлением YARN, читает заранее загруженный CSV из HDFS, преобразует данные и сохраняет месячные агрегаты в таблицу Hive.

Для запуска использованы Prefect 3.9.8, Spark 3.5.9 и Hadoop 3.4.3. Скрипты запускаются с edge-ноды `team-17-en`.

| Узел | Роль в выполнении задания |
| --- | --- |
| `team-17-en` | Prefect, драйвер Spark, Hive Metastore и HiveServer2 |
| `team-17-nn` | NameNode, DataNode и ResourceManager |
| `team-17-00`, `team-17-01` | DataNode и NodeManager |

## Автоматическое развёртывание

На edge-ноде нужны Python 3.11–3.15 с модулем `venv`, доступ к индексу Python-пакетов при установке и возможность запускать команды от имени пользователя `hadoop` через `sudo` без пароля. HDFS, YARN, Spark и Hive настраиваются по [инструкции hw-4](../hw-4/README.md).

Если исходный файл ещё не загружен, из корня репозитория один раз выполните:

```bash
./hw-4/scripts/14-upload-raw.sh
```

Запуск потока на учебном кластере:

```bash
HW5_YARN_RM_HOST=team-17-nn ./hw-5/deploy.sh
```

`deploy.sh` читает параметры из `hw-4/config/cluster.env`, создаёт виртуальное окружение, устанавливает Prefect из `requirements.txt` и запускает поток `hw5-sales-on-yarn` с временным локальным сервером Prefect. При первом создании окружения интерпретатор можно указать через `HW5_PYTHON`, например `HW5_PYTHON=python3.12`. Если `HW5_YARN_RM_HOST` не задан, используется адрес из конфигурации Hadoop.

## Поток обработки данных

1. **`check-hdfs-input`** проверяет, что по адресу `hdfs://team-17-nn:9000/data/raw/sales/sales.csv` есть непустой файл.
2. **`run-spark-etl`** запускает [Scala-задачу из hw-4](../hw-4/spark/sales_etl.scala) через `spark-shell --master yarn --deploy-mode client`. Spark читает CSV из HDFS и подключается к общему Hive Metastore по адресу `thrift://team-17-en:9083`.
3. **`check-yarn-application`** проверяет по идентификатору приложения, что текущий запуск Spark завершился со статусом `SUCCEEDED`.
4. **`verify-hive-table`** читает строки и список партиций через HiveServer2 с помощью Beeline. Поток сверяет число строк и партиций с выводом Spark, а затем подсчитывает число заказов и итоговую выручку.

Spark приводит `order_id` к `bigint`, `order_date` к `date`, `quantity` к `int` и `price` к `decimal(10,2)`. Записи без идентификатора, даты, цены или положительного количества отбрасываются. Для остальных рассчитывается `revenue = quantity * price`. Затем по году, месяцу, региону и товару вычисляются число заказов, количество проданных единиц, выручка и средняя цена.

Spark сохраняет результат в ORC-таблицу `homework.sales_monthly_prefect`, партиционированную по `sale_year` и `sale_month`. Повторный запуск пересоздаёт таблицу.

## Ручное выполнение

На edge-ноде в папке `hw-5` можно запустить тот же поток напрямую:

```bash
source ../hw-4/config/cluster.env
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt

export HADOOP_USER HADOOP_HOME SPARK_HOME HIVE_HOST HIVE_HOME HS2_PORT HIVE_DB
export HW5_INPUT="hdfs://${NN_HOST}:${NN_RPC_PORT}${RAW_SALES_DIR}/sales.csv"
export HW5_YARN_RM_HOST=team-17-nn
export PREFECT_SERVER_EPHEMERAL_ENABLED=true
export PREFECT_SERVER_ANALYTICS_ENABLED=false
.venv/bin/python flow.py
```

## Проверка

Чтобы проверить приложение в YARN вручную, подставьте его идентификатор из журнала Prefect:

```bash
sudo -n -u hadoop /opt/hadoop/bin/yarn application \
  -D yarn.resourcemanager.hostname=team-17-nn \
  -status application_1794162739175_0009
```

В отчёте YARN должны быть `State : FINISHED` и `Final-State : SUCCEEDED`.

На edge-ноде список партиций и пример данных можно посмотреть через Beeline:

```bash
cd /tmp
sudo -n -u hadoop -H /opt/apache-hive-4.0.0-alpha-2-bin/bin/beeline \
  -u jdbc:hive2://team-17-en:10000/homework -n hadoop \
  -e 'SET hive.fetch.task.conversion=more;
      SHOW PARTITIONS sales_monthly_prefect;
      SELECT sale_year, sale_month, region, product, orders, revenue
      FROM sales_monthly_prefect LIMIT 10;'
```

## Итоги работы

Поток Prefect `agate-oryx` завершился в состоянии `Completed`. Spark прочитал 6000 строк из HDFS и обработал их в приложении `application_1794162739175_0009`. При чтении итоговой таблицы через HiveServer2 проверка подтвердила:

| Показатель | Результат |
| --- | ---: |
| Строк в итоговой таблице | 480 |
| Партиций | 12 |
| Заказов | 6000 |
| Суммарная выручка | 3703770.06 |

[Журнал потока и проверки Hive](artifacts/cluster-run.txt)

Приложение Spark в ResourceManager:

![Приложение Spark завершилось со статусом SUCCEEDED в YARN](artifacts/yarn-application.png)
