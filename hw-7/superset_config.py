import os
from pathlib import Path

runtime = Path(os.environ["HW7_RUNTIME"])
SECRET_KEY = (runtime / "secret_key").read_text().strip()
SQLALCHEMY_DATABASE_URI = f"sqlite:///{runtime / 'superset.db'}"
WTF_CSRF_ENABLED = True
