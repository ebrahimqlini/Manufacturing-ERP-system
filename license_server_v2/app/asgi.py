"""ASGI entry point used by Uvicorn.

Kept separate from ``app.main`` so importing the factory (for tests) has no
filesystem side effects.
"""

from app.main import create_app

app = create_app()
