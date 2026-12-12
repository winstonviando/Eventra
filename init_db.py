"""
init_db.py - (re)build the Eventra MySQL database from the files in sql/.

Usage (from the project root, with .env filled in):
    python init_db.py          # asks before dropping an existing 'eventra' database
    python init_db.py --yes    # no prompt

Order: sql/01_schema.sql first (it drops and recreates the database), then every
sql/02_seed*.sql file in alphabetical order.
"""
import glob
import os
import sys

import mysql.connector
from dotenv import load_dotenv

load_dotenv()

DB_NAME = os.getenv("MYSQL_DATABASE", "eventra")
SQL_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "sql")
SCHEMA_FILE = os.path.join(SQL_DIR, "01_schema.sql")
SEED_FILES = sorted(glob.glob(os.path.join(SQL_DIR, "02_seed*.sql")))

config = {
    "user": os.getenv("MYSQL_USER", "root"),
    "password": os.getenv("MYSQL_PASSWORD", ""),
    "host": os.getenv("MYSQL_HOST", "127.0.0.1"),
    "port": int(os.getenv("MYSQL_PORT", 3306)),
}


def split_statements(script):
    """Split a SQL script into statements.

    Skips '-- ' comment lines and ignores semicolons inside quotes or backticks.
    (Fine for DDL/DML scripts; it does not support DELIMITER or stored procedures.)
    """
    statements, buf, quote = [], [], None
    for line in script.splitlines():
        if quote is None and line.lstrip().startswith("--"):
            continue
        for ch in line:
            if quote:
                if ch == quote:
                    quote = None
            elif ch in ("'", '"', "`"):
                quote = ch
            elif ch == ";":
                stmt = "".join(buf).strip()
                if stmt:
                    statements.append(stmt)
                buf = []
                continue
            buf.append(ch)
        buf.append("\n")
    tail = "".join(buf).strip()
    if tail:
        statements.append(tail)
    return statements


def database_exists(connection, db_name):
    cursor = connection.cursor()
    try:
        cursor.execute(
            "SELECT 1 FROM INFORMATION_SCHEMA.SCHEMATA WHERE SCHEMA_NAME = %s", (db_name,)
        )
        return cursor.fetchone() is not None
    finally:
        cursor.close()


def run_sql_file(connection, path):
    label = os.path.relpath(path, os.path.dirname(SQL_DIR))
    with open(path, "r", encoding="utf-8") as handle:
        statements = split_statements(handle.read())
    cursor = connection.cursor()
    try:
        for stmt in statements:
            cursor.execute(stmt)
            if cursor.with_rows:
                cursor.fetchall()
        connection.commit()
        print(f"OK  {label} ({len(statements)} statements)")
    except mysql.connector.Error as err:
        connection.rollback()
        print(f"ERROR in {label}: {err}\n  while running: {stmt[:120]!r}")
        sys.exit(1)
    finally:
        cursor.close()


def main():
    if not os.path.exists(SCHEMA_FILE):
        print(f"Schema file not found: {SCHEMA_FILE}")
        sys.exit(1)

    try:
        connection = mysql.connector.connect(**config)
    except mysql.connector.Error as err:
        print(f"Cannot connect to MySQL at {config['host']}:{config['port']}: {err}")
        print("Check your .env file (MYSQL_HOST, MYSQL_USER, MYSQL_PASSWORD).")
        sys.exit(1)

    try:
        if database_exists(connection, DB_NAME) and "--yes" not in sys.argv:
            answer = input(
                f"Database '{DB_NAME}' already exists. DROP it, delete all data and recreate? [y/N]: "
            ).strip().lower()
            if answer not in ("y", "yes"):
                print("Cancelled. Nothing was changed.")
                return
        cursor = connection.cursor()
        cursor.execute(f"DROP DATABASE IF EXISTS `{DB_NAME}`")
        cursor.execute(
            f"CREATE DATABASE `{DB_NAME}` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
        )
        cursor.execute(f"USE `{DB_NAME}`")
        cursor.close()
        run_sql_file(connection, SCHEMA_FILE)
        for seed in SEED_FILES:
            run_sql_file(connection, seed)
        print("Database ready.")
    finally:
        connection.close()


if __name__ == "__main__":
    main()
