-- Avatar and notification/config payloads live in owned_records.
-- One kind per user (avatar, notifications, …).
CREATE UNIQUE INDEX IF NOT EXISTS owned_records_user_kind_uidx
  ON owned_records (user_id, kind);
