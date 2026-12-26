"""Runs the admin UI's JavaScript validation tests through Node."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

import pytest

SERVER_ROOT = Path(__file__).resolve().parent.parent


def test_factory_validation_frontend() -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is not installed")
    result = subprocess.run(
        [node, "--test", "tests/frontend/factory_validation.test.cjs"],
        cwd=SERVER_ROOT,
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    assert result.returncode == 0, result.stdout + result.stderr
