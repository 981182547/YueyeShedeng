"""Operator-only factory step. Never ship this tool/database/CSV to customers."""
from pathlib import Path
import argparse
import csv
import os
import re
import secrets

from app.database import get_conn, init_db
from app.services.identity import MAC


def provision(device_id: str, target: Path) -> None:
    device_id = device_id.lower()
    if not re.fullmatch(MAC, device_id):
        raise ValueError("Use the Wi-Fi STA MAC printed on the board screen/serial log")
    init_db()
    with get_conn() as conn:
        conn.execute("BEGIN IMMEDIATE")
        row = conn.execute("SELECT factory_key FROM device_identity WHERE device_id=?", (device_id,)).fetchone()
        key = row[0] if row else secrets.token_hex(32)
        conn.execute("INSERT OR IGNORE INTO device_identity(device_id, factory_key) VALUES (?, ?)", (device_id, key))
        target.parent.mkdir(parents=True, exist_ok=True)
        # Exclusive creation avoids accidentally overwriting another unit's credentials.
        descriptor = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, "w", newline="", encoding="utf-8") as handle:
            writer = csv.writer(handle)
            writer.writerows([
                ["key", "type", "encoding", "value"],
                ["factory_id", "namespace", "", ""],
                ["device_id", "data", "string", device_id],
                ["key", "data", "string", key],
            ])
    print("Factory identity registered; private NVS CSV written. No credential printed.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--mac", required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    provision(args.mac, args.out)
