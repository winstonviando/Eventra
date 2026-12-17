"""
db.py  --  the only way the pages talk to MySQL.

No ORM and no Django models: every page calls one stored procedure with raw SQL
(CALL ...) and renders the result sets it returns. All data processing (validation,
filtering, totals, messages) is done by the procedures, views and triggers in sql/.
"""
from django.db import connection


def call(procedure, args=()):
    """CALL a stored procedure; return every result set as a list of dict rows."""
    placeholders = ", ".join(["%s"] * len(args))
    with connection.cursor() as cur:
        cur.execute(f"CALL {procedure}({placeholders})", list(args))
        result_sets = []
        while True:
            if cur.description:
                columns = [c[0] for c in cur.description]
                result_sets.append([dict(zip(columns, row)) for row in cur.fetchall()])
            if not cur.nextset():
                return result_sets


def error_message(exc):
    """The MESSAGE_TEXT of a SIGNAL raised by a procedure or trigger."""
    return exc.args[1] if len(exc.args) > 1 else str(exc)
