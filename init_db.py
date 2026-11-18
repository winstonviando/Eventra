import os
import sys
import mysql.connector
from dotenv import load_dotenv

load_dotenv()

DB_NAME = "eventra"
SQL_FILE = "src/schema_mysql.sql"       
DATA_FILE = "src/sample_data_mysql.sql"  

config = {
    "user": os.getenv("MYSQL_USER"),
    "password": os.getenv("MYSQL_PASSWORD"),
    "host": os.getenv("MYSQL_HOST", "127.0.0.1"),
    "port": int(os.getenv("MYSQL_PORT", 3306)),
    "raise_on_warnings": False,  
}


def database_or_tables_exist(connection, db_name):
    cursor = connection.cursor()
    try:
        cursor.execute(
            "SELECT SCHEMA_NAME FROM INFORMATION_SCHEMA.SCHEMATA WHERE SCHEMA_NAME = %s",
            (db_name,),
        )
        if cursor.fetchone() is None:
            return False, []

        cursor.execute(
            "SELECT TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_SCHEMA = %s",
            (db_name,),
        )
        tables = [row[0] for row in cursor.fetchall()]
        return True, tables
    finally:
        cursor.close()


def setup_database(connection, db_name):
    db_exists, existing_tables = database_or_tables_exist(connection, db_name)

    if db_exists:
        if existing_tables:
            print(
                f"Database '{db_name}' already exists with {len(existing_tables)} table(s): "
                f"{', '.join(existing_tables)}"
            )
        else:
            print(f"Database '{db_name}' already exists (currently empty).")

        choice = input(
            f"Do you want to DROP '{db_name}', remove all existing data, and recreate it? [y/N]: "
        ).strip().lower()

        if choice not in ("y", "yes"):
            print("Operation cancelled. Existing database was not modified.")
            sys.exit(0)

    cursor = connection.cursor()
    try:
        if db_exists:
            print(f"Dropping existing database '{db_name}'...")
            cursor.execute(f"DROP DATABASE `{db_name}`")

        print(f"Creating database '{db_name}'...")
        cursor.execute(
            f"CREATE DATABASE `{db_name}` "
            f"CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
        )
        cursor.execute(f"USE `{db_name}`")
    except mysql.connector.Error as err:
        print(f"Failed setting up database: {err}")
        sys.exit(1)
    finally:
        cursor.close()


def execute_sql_file(connection, filepath, label="SQL file"):
    if not os.path.exists(filepath):
        print(f"Skipping {label}: '{filepath}' not found.")
        return

    with open(filepath, "r", encoding="utf-8") as file:
        sql_script = file.read()

    cursor = connection.cursor()
    try:
        cursor.execute(sql_script)

        for result_set in cursor.fetchsets():
            if result_set:
                print(f"Rows returned: {result_set}")

        connection.commit()
        print(f"{label} ('{filepath}') executed successfully.")
    except mysql.connector.Error as err:
        print(f"Error executing {label} ('{filepath}'): {err}")
        connection.rollback()
        sys.exit(1)
    finally:
        cursor.close()


if __name__ == "__main__":
    connection = mysql.connector.connect(**config)
    try:
        setup_database(connection, DB_NAME)
        execute_sql_file(connection, SQL_FILE, label="Schema DDL")
        execute_sql_file(connection, DATA_FILE, label="Sample data")
    finally:
        connection.close()