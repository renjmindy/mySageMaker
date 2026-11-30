"""User management CLI.

Run inside the backend container:

    docker compose exec backend python -m scripts.users list
    docker compose exec backend python -m scripts.users create alice@example.com --name "Alice"
    docker compose exec backend python -m scripts.users reset  alice@example.com
    docker compose exec backend python -m scripts.users delete alice@example.com

Passwords are read interactively (never on the command line) and hashed with
the same bcrypt code the API uses.
"""

from __future__ import annotations

import argparse
import getpass
import sys

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.auth.security import hash_password
from app.db import SessionLocal
from app.models import User


MIN_PASSWORD_LEN = 8


def _prompt_password(label: str = "Password") -> str:
    while True:
        p1 = getpass.getpass(f"{label}: ")
        if len(p1) < MIN_PASSWORD_LEN:
            print(f"  password must be at least {MIN_PASSWORD_LEN} characters", file=sys.stderr)
            continue
        p2 = getpass.getpass(f"{label} (confirm): ")
        if p1 != p2:
            print("  passwords do not match, try again", file=sys.stderr)
            continue
        return p1


def cmd_list(_args: argparse.Namespace) -> int:
    with SessionLocal() as db:
        rows = db.execute(select(User).order_by(User.created_at)).scalars().all()
    if not rows:
        print("(no users)")
        return 0
    print(f"{'EMAIL':40}  {'DISPLAY NAME':20}  CREATED")
    for u in rows:
        print(f"{u.email:40}  {u.display_name:20}  {u.created_at:%Y-%m-%d %H:%M}")
    print(f"\n{len(rows)} user(s)")
    return 0


def cmd_create(args: argparse.Namespace) -> int:
    email = args.email.strip().lower()
    display = args.name or email.split("@")[0]
    password = _prompt_password()
    with SessionLocal() as db:
        user = User(email=email, display_name=display, password_hash=hash_password(password))
        db.add(user)
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
            print(f"error: a user with email {email!r} already exists", file=sys.stderr)
            return 1
    print(f"created: {email}  (display name: {display})")
    return 0


def cmd_reset(args: argparse.Namespace) -> int:
    email = args.email.strip().lower()
    with SessionLocal() as db:
        user = db.execute(select(User).where(User.email == email)).scalar_one_or_none()
        if user is None:
            print(f"error: no user with email {email!r}", file=sys.stderr)
            return 1
        password = _prompt_password("New password")
        user.password_hash = hash_password(password)
        db.commit()
    print(f"password reset for {email}")
    return 0


def cmd_delete(args: argparse.Namespace) -> int:
    email = args.email.strip().lower()
    with SessionLocal() as db:
        user = db.execute(select(User).where(User.email == email)).scalar_one_or_none()
        if user is None:
            print(f"error: no user with email {email!r}", file=sys.stderr)
            return 1
        if not args.yes:
            answer = input(
                f"Delete {email} and ALL of their chat sessions? [y/N] "
            ).strip().lower()
            if answer not in ("y", "yes"):
                print("aborted")
                return 1
        db.delete(user)
        db.commit()
    print(f"deleted: {email}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="users", description="Manage users for the RAG backend")
    sub = parser.add_subparsers(dest="cmd", required=True)

    sub.add_parser("list", help="list all users").set_defaults(func=cmd_list)

    p_create = sub.add_parser("create", help="create a new user")
    p_create.add_argument("email")
    p_create.add_argument("--name", help="display name (default: part before @)")
    p_create.set_defaults(func=cmd_create)

    p_reset = sub.add_parser("reset", help="reset a user's password")
    p_reset.add_argument("email")
    p_reset.set_defaults(func=cmd_reset)

    p_del = sub.add_parser("delete", help="delete a user and all their sessions")
    p_del.add_argument("email")
    p_del.add_argument("-y", "--yes", action="store_true", help="skip confirmation")
    p_del.set_defaults(func=cmd_delete)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
