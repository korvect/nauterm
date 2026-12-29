use super::*;

pub(super) fn legacy_database() -> NautermDatabase {
    with_legacy_tables(NautermDatabase::open_in_memory().unwrap())
}

fn with_legacy_tables(db: NautermDatabase) -> NautermDatabase {
    db.connection
        .execute_batch("DROP TABLE hosts; DROP TABLE groups;")
        .unwrap();
    db.connection
        .execute_batch(include_str!("profile_v7.sql"))
        .unwrap();
    schema::create_device_tracking_triggers(&db.connection, &["groups", "hosts"]).unwrap();
    db.connection
        .pragma_update(None, "user_version", 7)
        .unwrap();
    db
}

fn config(db: &NautermDatabase, table: &str, id: i64) -> Value {
    let text: String = db
        .connection
        .query_row(
            &format!("SELECT config FROM {table} WHERE id = ?"),
            [id],
            |r| r.get(0),
        )
        .unwrap();
    serde_json::from_str(&text).unwrap()
}

#[test]
fn encrypted_v7_upgrade_preserves_settings_extensions_and_sync_stamps() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("profile.sqlite");
    let legacy = with_legacy_tables(NautermDatabase::open(&path).unwrap());
    legacy.connection.execute_batch(r#"
        INSERT INTO groups(id, uuid, name, theme_id, dark_theme_id, telnet_theme_id,
          telnet_dark_theme_id, encoding, telnet_encoding, mosh_enabled, mosh_server_command,
          environment_variables, created_device_id, updated_device_id)
        VALUES (1, 'parent', 'Parent', 'light', 'dark', 'day', 'night', 'UTF-8', 'GBK',
          1, 'mosh-server', '[{"variable":"LANG","value":"中文"}]', 'first', 'other');
        INSERT INTO hosts(id, uuid, name, host, ssh_enabled) VALUES (1, 'hop', 'Hop', 'hop.test', 1);
        INSERT INTO hosts(id, uuid, name, group_uuid, host, ssh_enabled, mosh_enabled,
          encoding, telnet_encoding, telnet_enabled, telnet_dark_theme_id, environment_variables,
          config, updated_at, version, created_device_id, updated_device_id)
        VALUES (2, 'remote', 'Remote', 'parent', 'remote.test', 1, 0, 'Big5', 'UTF-8', 1, 'night',
          '[{"variable":"TOKEN","value":"private"}]',
          '{"icon":"linux","ssh":{"jump_hosts":["hop"],"compatibility_mode":true,"other":3}}',
          42, 9, 'first', 'other');
        INSERT INTO hosts(id, uuid, name, type, theme_id, dark_theme_id, serial_port, serial_baud_rate, config)
        VALUES (3, 'local', 'Local', 'local', 'l', 'd', NULL, NULL, '{}'),
               (4, 'serial', 'Serial', 'serial', 'l', 'd', 'COM3', 9600, '{"serial":{"encoding":"GBK","data_bits":7}}');
        INSERT INTO hosts(id, uuid, name, theme_id, deleted_at) VALUES (5, 'deleted', 'Gone', 'l', 23);
    "#).unwrap();
    drop(legacy);

    let mut db = NautermDatabase::open(&path).unwrap();
    assert_eq!(db.schema_version().unwrap(), SCHEMA_VERSION);
    for table in ["hosts", "groups"] {
        for (column, _) in profile::FIELDS {
            let count: i64 = db
                .connection
                .query_row(
                    "SELECT COUNT(*) FROM pragma_table_info(?) WHERE name = ?",
                    [table, *column],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(count, 0, "{table}.{column}");
        }
    }
    assert_eq!(
        config(&db, "groups", 1),
        json!({
            "theme":{"light":"light","dark":"dark"},
            "ssh":{"encoding":"UTF-8","mosh":{"enabled":true,"server_command":"mosh-server"}},
            "telnet":{"encoding":"GBK","theme":{"light":"day","dark":"night"}},
            "environment_variables":[{"variable":"LANG","value":"中文"}]
        })
    );
    let mut group = db.get_group(1).unwrap().unwrap();
    assert_eq!(group.mosh_enabled, Some(true));
    assert_eq!(group.updated_device_id.as_deref(), Some("other"));
    let mut host = db.get_host(2).unwrap().unwrap();
    assert_eq!(host.group_id, Some(1));
    assert_eq!(host.theme_id, None);
    assert_eq!(host.mosh_enabled, Some(false));
    assert_eq!(host.encoding.as_deref(), Some("Big5"));
    assert_eq!(host.telnet_encoding.as_deref(), Some("UTF-8"));
    assert_eq!(host.environment_variables[0].value, "private");
    assert_eq!(
        json!(host.config),
        json!({"icon":"linux","ssh":{"jump_hosts":["hop"],"compatibility_mode":true,"other":3}})
    );
    assert_eq!(config(&db, "hosts", 2)["ssh"]["mosh"]["enabled"], false);
    assert!(db.connection.query_row(
        "SELECT updated_at = 42 AND version = 9 AND updated_device_id = 'other' FROM hosts WHERE id = 2",
        [], |r| r.get::<_,bool>(0)
    ).unwrap());
    assert!(!serde_json::to_string(&db.list_hosts(Some(1)).unwrap())
        .unwrap()
        .contains("private"));
    for id in [3, 4] {
        let entry = db.get_host(id).unwrap().unwrap();
        assert_eq!(entry.theme_id.as_deref(), Some("l"));
        assert_eq!(entry.dark_theme_id.as_deref(), Some("d"));
        assert_eq!(entry.mosh_enabled, None);
    }
    let serial = db.get_host(4).unwrap().unwrap();
    assert_eq!(
        serial.config["serial"],
        json!({"encoding":"GBK","data_bits":7})
    );
    assert_eq!(config(&db, "hosts", 5)["theme"]["light"], "l");
    assert!(db.get_host(5).unwrap().is_none());

    group.dark_theme_id = None;
    db.save_group(&group).unwrap();
    assert_eq!(config(&db, "groups", 1)["theme"], json!({"light":"light"}));
    host.mosh_enabled = None;
    host.environment_variables.clear();
    db.save_host(&host).unwrap();
    drop(db);
    let reopened = NautermDatabase::open(&path).unwrap();
    let saved = reopened.get_host(2).unwrap().unwrap();
    assert_eq!(saved.config, host.config);
    assert_eq!(saved.mosh_enabled, None);
    assert!(saved.environment_variables.is_empty());
    assert_ne!(saved.updated_device_id.as_deref(), Some("other"));
}

#[test]
fn invalid_legacy_extension_rolls_back_both_tables_and_triggers() {
    let mut db = legacy_database();
    db.connection.execute_batch(r#"
        INSERT INTO groups(uuid, name, theme_id) VALUES ('parent', 'Parent', 'original');
        INSERT INTO hosts(uuid, name, mosh_enabled, config) VALUES ('bad', 'Bad', 1, '{"ssh":"not an object"}');
    "#).unwrap();
    assert!(NautermDatabase::ensure_schema(&mut db.connection).is_err());
    assert_eq!(db.schema_version().unwrap(), 7);
    assert!(db.connection.prepare("SELECT config FROM groups").is_err());
    let original: String = db
        .connection
        .query_row("SELECT theme_id FROM groups", [], |r| r.get(0))
        .unwrap();
    assert_eq!(original, "original");
    let triggers: i64 = db
        .connection
        .query_row(
            "SELECT COUNT(*) FROM sqlite_schema
         WHERE type='trigger' AND tbl_name IN ('groups', 'hosts')",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(triggers, 4);
    db.connection
        .execute("UPDATE hosts SET config = '{}'", [])
        .unwrap();
    NautermDatabase::ensure_schema(&mut db.connection).unwrap();
    assert_eq!(config(&db, "hosts", 1)["ssh"]["mosh"]["enabled"], true);
}
