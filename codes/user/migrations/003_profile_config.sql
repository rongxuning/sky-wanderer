-- Singleton per-user settings (avatar, config) live in owned_records under the
-- "setting:" kind prefix. One row per user and setting.
CREATE UNIQUE INDEX IF NOT EXISTS owned_records_user_setting_uidx
  ON owned_records (user_id, kind) WHERE kind LIKE 'setting:%';
