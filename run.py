from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
VENDOR = ROOT / "vendor"

sys.path.insert(0, str(ROOT))

# Пакеты из ./vendor — только резерв: если зависимости установлены в обычный
# Python (pip install -r requirements.txt), используем их, а не старую копию.
try:
    import uvicorn  # noqa: F401
except ImportError:
    if not VENDOR.is_dir():
        raise
    sys.path.insert(0, str(VENDOR))

import uvicorn  # noqa: E402

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="ChargeOps — личные кабинеты")
    parser.add_argument("--host", default=os.environ.get("APP_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("APP_PORT", "8000")))
    parser.add_argument("--reload", action="store_true")
    args = parser.parse_args()

    print(f"http://{args.host}:{args.port}  (вход: admin@evcharge.local / password)")
    uvicorn.run(
        "app.main:app",
        host=args.host,
        port=args.port,
        reload=args.reload,
        log_level="info",
    )

#postgres /password of postgreSQL
# db\start-db.cmd
# python -c "from app import config; print(config.safe_dsn())"
# python run.py
