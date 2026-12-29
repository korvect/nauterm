-- Frozen schema 7 tables for migration tests.
CREATE TABLE groups (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  uuid TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  parent_uuid TEXT,
  identity_uuid TEXT,
  proxy_uuid TEXT,
  port INTEGER CHECK (port IS NULL OR port BETWEEN 1 AND 65535),
  username TEXT,
  password TEXT,
  theme_id TEXT,
  dark_theme_id TEXT,
  startup_snippet_uuid TEXT,
  ssh_enabled INTEGER CHECK (ssh_enabled IS NULL OR ssh_enabled IN (0, 1)),
  mosh_enabled INTEGER CHECK (mosh_enabled IS NULL OR mosh_enabled IN (0, 1)),
  mosh_server_command TEXT,
  telnet_enabled INTEGER CHECK (telnet_enabled IS NULL OR telnet_enabled IN (0, 1)),
  telnet_identity_uuid TEXT,
  telnet_username TEXT,
  telnet_password TEXT,
  telnet_port INTEGER CHECK (telnet_port IS NULL OR telnet_port BETWEEN 1 AND 65535),
  telnet_theme_id TEXT,
  telnet_dark_theme_id TEXT,
  environment_variables TEXT
    CHECK (
      environment_variables IS NULL OR
      (json_valid(environment_variables) AND json_type(environment_variables) = 'array')
    ),
  encoding TEXT,
  telnet_encoding TEXT,
  key_uuid TEXT,
  created_at INTEGER NOT NULL DEFAULT (CAST(unixepoch('subsec') * 1000 AS INTEGER)),
  updated_at INTEGER NOT NULL DEFAULT (CAST(unixepoch('subsec') * 1000 AS INTEGER)),
  deleted_at INTEGER,
  version INTEGER NOT NULL DEFAULT 1,
  created_device_id TEXT,
  updated_device_id TEXT,
  FOREIGN KEY (parent_uuid) REFERENCES groups(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (identity_uuid) REFERENCES identities(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (proxy_uuid) REFERENCES proxies(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (telnet_identity_uuid) REFERENCES identities(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (key_uuid) REFERENCES keys(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (startup_snippet_uuid) REFERENCES snippets(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE hosts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  uuid TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  group_uuid TEXT,
  identity_uuid TEXT,
  proxy_uuid TEXT,
  host TEXT,
  port INTEGER CHECK (port IS NULL OR port BETWEEN 1 AND 65535),
  username TEXT,
  password TEXT,
  theme_id TEXT,
  dark_theme_id TEXT,
  startup_snippet_uuid TEXT,
  ssh_enabled INTEGER CHECK (ssh_enabled IS NULL OR ssh_enabled IN (0, 1)),
  mosh_enabled INTEGER CHECK (mosh_enabled IS NULL OR mosh_enabled IN (0, 1)),
  mosh_server_command TEXT,
  telnet_enabled INTEGER CHECK (telnet_enabled IS NULL OR telnet_enabled IN (0, 1)),
  telnet_identity_uuid TEXT,
  telnet_username TEXT,
  telnet_password TEXT,
  telnet_port INTEGER CHECK (telnet_port IS NULL OR telnet_port BETWEEN 1 AND 65535),
  telnet_theme_id TEXT,
  telnet_dark_theme_id TEXT,
  environment_variables TEXT
    CHECK (
      environment_variables IS NULL OR
      (json_valid(environment_variables) AND json_type(environment_variables) = 'array')
    ),
  encoding TEXT,
  telnet_encoding TEXT,
  type TEXT NOT NULL DEFAULT 'remote',
  key_uuid TEXT,
  shell_path TEXT,
  work_dir TEXT,
  os TEXT,
  distro TEXT,
  serial_port TEXT,
  serial_baud_rate INTEGER CHECK (serial_baud_rate IS NULL OR serial_baud_rate BETWEEN 1 AND 4294967295),
  config TEXT NOT NULL DEFAULT '{}'
    CHECK (json_valid(config) AND json_type(config) = 'object'),
  created_at INTEGER NOT NULL DEFAULT (CAST(unixepoch('subsec') * 1000 AS INTEGER)),
  updated_at INTEGER NOT NULL DEFAULT (CAST(unixepoch('subsec') * 1000 AS INTEGER)),
  deleted_at INTEGER,
  version INTEGER NOT NULL DEFAULT 1,
  created_device_id TEXT,
  updated_device_id TEXT,
  FOREIGN KEY (group_uuid) REFERENCES groups(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (identity_uuid) REFERENCES identities(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (proxy_uuid) REFERENCES proxies(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (telnet_identity_uuid) REFERENCES identities(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (key_uuid) REFERENCES keys(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (startup_snippet_uuid) REFERENCES snippets(uuid)
    ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED
);

CREATE INDEX idx_groups_parent_uuid ON groups(parent_uuid)
  WHERE deleted_at IS NULL;

CREATE INDEX idx_hosts_group_uuid ON hosts(group_uuid, name COLLATE NOCASE)
  WHERE deleted_at IS NULL;

CREATE INDEX idx_hosts_proxy_uuid ON hosts(proxy_uuid)
  WHERE deleted_at IS NULL;

CREATE INDEX idx_hosts_type ON hosts(type, name COLLATE NOCASE)
  WHERE deleted_at IS NULL;
