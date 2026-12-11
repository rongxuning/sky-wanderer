ALTER TABLE users ADD COLUMN uid text;

DO $$
DECLARE
  rec record;
  candidate text;
BEGIN
  FOR rec IN SELECT id FROM users WHERE uid IS NULL OR uid !~ '^[0-9]{10}$' LOOP
    LOOP
      candidate := lpad((floor(random() * 10000000000))::bigint::text, 10, '0');
      EXIT WHEN NOT EXISTS (SELECT 1 FROM users WHERE uid = candidate);
    END LOOP;
    UPDATE users SET uid = candidate WHERE id = rec.id;
  END LOOP;
END $$;

ALTER TABLE users ALTER COLUMN uid SET NOT NULL;

ALTER TABLE users ADD CONSTRAINT users_uid_digits CHECK (uid ~ '^[0-9]{10}$');

CREATE UNIQUE INDEX users_uid_key ON users (uid);
