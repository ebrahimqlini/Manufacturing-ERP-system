"""SQLite write-transaction helper.

SQLite serializes writers at the database level, but only once a write
transaction actually holds the RESERVED lock. Python's ``sqlite3`` driver in its
legacy (default) transaction mode does not emit ``BEGIN`` for ``SELECT``
statements, so a plain SQLAlchemy ``Session`` read-check-write sequence is not
atomic across connections.

Security-sensitive flows therefore begin an explicit ``BEGIN IMMEDIATE`` before
their first read. This acquires the SQLite write lock up front and blocks (up to
``PRAGMA busy_timeout``) any other writer, including a writer in another
process. Combined with conditional ``UPDATE ... WHERE ... IS NULL`` statements,
single-use tokens, single-use challenges and device-limit counts are enforced by
the database rather than by a process-local ``threading.Lock``.

Guarantees and limits:

* Same process, same or different sessions: serialized by SQLite.
* Multiple processes on the same database file: serialized by SQLite's file
  locking, as long as every writer uses ``write_transaction`` (or an equivalent
  explicit ``BEGIN IMMEDIATE``).
* A writer that does not use this helper (external SQLite client, ad-hoc script)
  can still interleave reads; the conditional updates remain the final guard.
* It is not a distributed lock. Do not place the SQLite file on a filesystem
  that does not provide reliable POSIX/Windows byte-range locking (for example,
  some network shares).
"""

from __future__ import annotations

from collections.abc import Iterator
from contextlib import contextmanager

from sqlalchemy import text
from sqlalchemy.exc import OperationalError
from sqlalchemy.orm import Session


class WriteConflictError(RuntimeError):
    """The write transaction could not be acquired/continued safely."""


@contextmanager
def write_transaction(session: Session) -> Iterator[None]:
    """Begin an immediate SQLite write transaction.

    The caller owns the commit: commit while the context is active. Any
    exception (including an ``HTTPException`` raised after an audited denial)
    rolls the transaction back when it leaves the block.
    """
    try:
        session.execute(text("BEGIN IMMEDIATE"))
    except OperationalError as exc:
        session.rollback()
        raise WriteConflictError(
            "The database write lock could not be acquired."
        ) from exc
    try:
        yield
    except BaseException:
        session.rollback()
        raise


def is_locked_error(exc: OperationalError) -> bool:
    """Return True for a transient SQLite busy/locked conflict."""
    message = str(exc).lower()
    return "locked" in message or "busy" in message


__all__ = ["WriteConflictError", "is_locked_error", "write_transaction"]
