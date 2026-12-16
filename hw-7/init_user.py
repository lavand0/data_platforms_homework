"""Create the first administrator in this homework's isolated Superset instance."""

import os
import secrets
from pathlib import Path

from superset.app import create_app

username = "user_asskogoreva"
password_file = Path(os.environ["HW7_RUNTIME"]) / "initial_password"

app = create_app()
with app.app_context():
    manager = app.appbuilder.sm
    if not manager.find_user(username=username):
        if not password_file.exists():
            with password_file.open("x") as handle:
                handle.write(secrets.token_urlsafe(27) + "\n")
        if not manager.add_user(
            username=username, first_name="Anna", last_name="Skogoreva",
            email="user_asskogoreva@example.invalid", role=manager.find_role("Admin"),
            password=password_file.read_text().strip(),
        ):
            raise RuntimeError(f"Could not create {username}")
