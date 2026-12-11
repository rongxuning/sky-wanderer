CREATE TABLE friend_requests (
  id text PRIMARY KEY,
  from_user_id text NOT NULL,
  to_user_id text NOT NULL,
  status text NOT NULL CHECK (status IN ('pending', 'accepted', 'declined')),
  created_at timestamptz NOT NULL
);

CREATE INDEX friend_requests_from ON friend_requests (from_user_id, status);
CREATE INDEX friend_requests_to ON friend_requests (to_user_id, status);

CREATE TABLE friendships (
  user_a text NOT NULL,
  user_b text NOT NULL,
  created_at timestamptz NOT NULL,
  PRIMARY KEY (user_a, user_b),
  CHECK (user_a < user_b)
);

CREATE TABLE live_sessions (
  id text PRIMARY KEY,
  host_user_id text NOT NULL,
  sport text NOT NULL,
  route_name text NOT NULL DEFAULT '',
  route jsonb,
  status text NOT NULL CHECK (status IN ('open', 'closed')),
  created_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL
);

CREATE TABLE live_members (
  session_id text NOT NULL REFERENCES live_sessions (id),
  user_id text NOT NULL,
  role text NOT NULL CHECK (role IN ('host', 'guest')),
  invite_status text NOT NULL CHECK (invite_status IN ('invited', 'joined', 'declined')),
  use_host_route boolean NOT NULL DEFAULT false,
  workout_state text NOT NULL CHECK (workout_state IN ('not_started', 'running', 'paused', 'finished')),
  PRIMARY KEY (session_id, user_id)
);

CREATE INDEX live_members_user ON live_members (user_id);

CREATE TABLE live_presence (
  session_id text NOT NULL,
  user_id text NOT NULL,
  state text NOT NULL,
  latitude double precision NOT NULL,
  longitude double precision NOT NULL,
  pace_sec_per_km double precision,
  heart_rate double precision,
  cadence double precision,
  updated_at timestamptz NOT NULL,
  PRIMARY KEY (session_id, user_id)
);
