-- P1 friends and teams. Training summaries and competitions are later migrations.

CREATE TABLE IF NOT EXISTS friendships (
  user_a text NOT NULL REFERENCES users (id),
  user_b text NOT NULL REFERENCES users (id),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (user_a, user_b),
  CHECK (user_a < user_b)
);

CREATE TABLE IF NOT EXISTS friend_requests (
  id text PRIMARY KEY,
  from_user_id text NOT NULL REFERENCES users (id),
  to_user_id text NOT NULL REFERENCES users (id),
  status text NOT NULL CHECK (status IN ('pending', 'accepted', 'rejected', 'cancelled')),
  created_at timestamptz NOT NULL,
  resolved_at timestamptz
);

CREATE UNIQUE INDEX IF NOT EXISTS friend_requests_pending_pair_idx
  ON friend_requests (from_user_id, to_user_id)
  WHERE status = 'pending';

CREATE TABLE IF NOT EXISTS teams (
  id text PRIMARY KEY,
  name text NOT NULL,
  avatar_url text,
  created_by text NOT NULL REFERENCES users (id),
  created_at timestamptz NOT NULL,
  member_limit integer NOT NULL DEFAULT 50,
  join_mode text NOT NULL DEFAULT 'invite' CHECK (join_mode IN ('invite', 'code'))
);

CREATE TABLE IF NOT EXISTS team_members (
  team_id text NOT NULL REFERENCES teams (id) ON DELETE CASCADE,
  user_id text NOT NULL REFERENCES users (id),
  role text NOT NULL CHECK (role IN ('owner', 'admin', 'member')),
  joined_at timestamptz NOT NULL,
  PRIMARY KEY (team_id, user_id)
);

CREATE TABLE IF NOT EXISTS team_invites (
  id text PRIMARY KEY,
  team_id text NOT NULL REFERENCES teams (id) ON DELETE CASCADE,
  code text UNIQUE,
  invited_user_id text REFERENCES users (id),
  created_by text NOT NULL REFERENCES users (id),
  expires_at timestamptz,
  created_at timestamptz NOT NULL
);

CREATE INDEX IF NOT EXISTS friendships_user_b_idx ON friendships (user_b);
CREATE INDEX IF NOT EXISTS friend_requests_from_user_idx ON friend_requests (from_user_id);
CREATE INDEX IF NOT EXISTS friend_requests_to_user_idx ON friend_requests (to_user_id);
CREATE INDEX IF NOT EXISTS team_members_user_idx ON team_members (user_id);
CREATE INDEX IF NOT EXISTS team_invites_team_idx ON team_invites (team_id);
