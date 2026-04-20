"""
Applies exported Open-WebUI artifacts to a fresh webui.db.

Run inside the open-webui container. Expects two artifact files to have
been copied in:
  /tmp/qwen3-tutor-model.json
  /tmp/audio-config.json

Requires: admin user already created (user.role == 'admin').
Idempotent: model row is upserted, audio config is merged.
"""
import json
import sqlite3
import sys
import time

DB_PATH = "/app/backend/data/webui.db"
MODEL_JSON = "/tmp/qwen3-tutor-model.json"
AUDIO_JSON = "/tmp/audio-config.json"


def main():
    with open(MODEL_JSON, "r", encoding="utf-8") as f:
        model = json.load(f)
    with open(AUDIO_JSON, "r", encoding="utf-8") as f:
        audio_cfg = json.load(f)

    conn = sqlite3.connect(DB_PATH)
    cur = conn.cursor()

    # --- admin lookup ---
    cur.execute(
        "SELECT id FROM user WHERE role = 'admin' ORDER BY created_at LIMIT 1"
    )
    row = cur.fetchone()
    if not row:
        print(
            "ERROR: no admin user found. Create admin at http://localhost:3000 first.",
            file=sys.stderr,
        )
        sys.exit(2)
    admin_id = row[0]
    print(f"admin user_id = {admin_id}")

    now = int(time.time())

    # --- upsert model ---
    meta_json = json.dumps(model["meta"], ensure_ascii=False)
    params_json = json.dumps(model["params"], ensure_ascii=False)
    cur.execute("SELECT id FROM model WHERE id = ?", (model["id"],))
    exists = cur.fetchone() is not None
    if exists:
        cur.execute(
            """UPDATE model
               SET user_id=?, base_model_id=?, name=?, meta=?, params=?,
                   updated_at=?, is_active=?
               WHERE id=?""",
            (
                admin_id,
                model["base_model_id"],
                model["name"],
                meta_json,
                params_json,
                now,
                int(model.get("is_active", 1)),
                model["id"],
            ),
        )
        print(f"model {model['id']}: updated")
    else:
        cur.execute(
            """INSERT INTO model
               (id, user_id, base_model_id, name, meta, params,
                created_at, updated_at, is_active)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""",
            (
                model["id"],
                admin_id,
                model["base_model_id"],
                model["name"],
                meta_json,
                params_json,
                now,
                now,
                int(model.get("is_active", 1)),
            ),
        )
        print(f"model {model['id']}: inserted")

    # --- merge audio config ---
    cur.execute("SELECT data FROM config WHERE id = 1")
    row = cur.fetchone()
    if not row:
        # Shouldn't happen; Open-WebUI creates config row on first boot.
        current = {"version": 0}
    else:
        current = json.loads(row[0])
    current["audio"] = audio_cfg
    new_data = json.dumps(current, ensure_ascii=False)
    if row:
        cur.execute(
            "UPDATE config SET data = ?, updated_at = CURRENT_TIMESTAMP WHERE id = 1",
            (new_data,),
        )
        print("config.audio: updated")
    else:
        cur.execute(
            "INSERT INTO config (id, data, version) VALUES (1, ?, 0)",
            (new_data,),
        )
        print("config: inserted")

    conn.commit()
    conn.close()
    print("done")


if __name__ == "__main__":
    main()
