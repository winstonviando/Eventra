"""
init_db.py - (re)build the Eventra MySQL database from the files in sql/.

Usage (from the project root, with .env filled in):
    python init_db.py          # asks before dropping an existing 'eventra' database
    python init_db.py --yes    # no prompt

Order (the database is dropped and recreated first):
    1. sql/01_schema.sql        tables
    2. sql/02_seed*.sql         sample data (alphabetical order)
    3. sql/03_views.sql         views used by the Django pages (dashboard, browse, checkout)
    4. sql/04_triggers.sql      triggers (business rules) + fn_make_id
    5. sql/queries_member1.sql  stored procedures: create order / pay / cancel / check in
    6. sql/05_app_procedures.sql one procedure per page (all page data processing)
Seed data is loaded before the triggers, so historic sample rows are not rejected.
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
OBJECT_FILES = [
    os.path.join(SQL_DIR, "03_views.sql"),
    os.path.join(SQL_DIR, "04_triggers.sql"),
    os.path.join(SQL_DIR, "queries_member1.sql"),
    os.path.join(SQL_DIR, "05_app_procedures.sql"),
]

config = {
    "user": os.getenv("MYSQL_USER", "root"),
    "password": os.getenv("MYSQL_PASSWORD", ""),
    "host": os.getenv("MYSQL_HOST", "127.0.0.1"),
    "port": int(os.getenv("MYSQL_PORT", 3306)),
}


def split_statements(script):
    """Split a SQL script into statements.

    Skips '-- ' comment lines and ignores delimiters inside quotes or backticks.
    Understands the MySQL client's DELIMITER command, so files with triggers,
    procedures and functions (DELIMITER $$ ... END$$ ... DELIMITER ;) work too.
    """
    statements, buf, quote, delim = [], [], None, ";"

    def flush():
        stmt = "".join(buf).strip()
        if stmt:
            statements.append(stmt)
        buf.clear()

    for line in script.splitlines():
        stripped = line.strip()
        if quote is None and stripped.upper().startswith("DELIMITER "):
            flush()
            delim = stripped.split(None, 1)[1].strip()
            continue
        if quote is None and stripped.startswith("--") and not buf:
            continue
        if quote is None and stripped.startswith("--"):
            buf.append("\n")
            continue
        i = 0
        while i < len(line):
            ch = line[i]
            if quote:
                if ch == quote:
                    quote = None
                buf.append(ch)
                i += 1
            elif ch in ("'", '"', "`"):
                quote = ch
                buf.append(ch)
                i += 1
            elif line.startswith(delim, i):
                flush()
                i += len(delim)
            else:
                buf.append(ch)
                i += 1
        buf.append("\n")
    flush()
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
        for path in OBJECT_FILES:
            run_sql_file(connection, path)
        print("Database ready.")
    finally:
        connection.close()


if __name__ == "__main__":
    main()
