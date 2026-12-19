use super::*;

fn conversation() -> AiConversationEntry {
    serde_json::from_value(json!({
        "title": "Inspect directory", "scope": "terminal",
        "messages": [{"role": "assistant", "content": "Checking.", "sequence": 0}]
    }))
    .unwrap()
}

#[test]
fn ai_message_provider_metadata_roundtrips_and_updates() {
    let mut database = NautermDatabase::open_in_memory().unwrap();
    let mut conversation = conversation();
    let metadata = json!({
        "google": {"parts": [
            {"text": "Checking."},
            {"functionCall": {"id": "call-1", "name": "run_terminal_command", "args": {"command": "pwd"}}, "thoughtSignature": "c2lnbmF0dXJl"},
            {"text": "", "thoughtSignature": "dGFpbA=="}
        ]},
        "future_protocol": {"opaque": [1, 2]}
    });
    conversation.messages[0].provider_metadata = metadata.as_object().unwrap().clone();
    let mut saved = database.save_ai_conversation(&conversation).unwrap();
    let restored = database
        .get_ai_conversation(saved.uuid.as_deref().unwrap())
        .unwrap()
        .unwrap();
    assert_eq!(
        restored.messages[0].provider_metadata,
        metadata.as_object().unwrap().clone()
    );
    saved.messages[0]
        .provider_metadata
        .get_mut("google")
        .unwrap()["parts"] = json!([
        {"text": "Done.", "thoughtSignature": "bmV3"}
    ]);
    let updated = database.save_ai_conversation(&saved).unwrap();
    assert_eq!(updated.messages[0].uuid, saved.messages[0].uuid);
    assert_eq!(
        updated.messages[0].provider_metadata,
        saved.messages[0].provider_metadata
    );
}

#[test]
fn schema_six_messages_receive_empty_provider_metadata() {
    let mut database = NautermDatabase::open_in_memory().unwrap();
    let saved = database.save_ai_conversation(&conversation()).unwrap();
    database
        .connection
        .execute_batch(
            "ALTER TABLE ai_messages DROP COLUMN provider_metadata; PRAGMA user_version = 6;",
        )
        .unwrap();
    NautermDatabase::ensure_schema(&mut database.connection).unwrap();
    let restored = database
        .get_ai_conversation(saved.uuid.as_deref().unwrap())
        .unwrap()
        .unwrap();
    assert_eq!(database.schema_version().unwrap(), SCHEMA_VERSION);
    assert_eq!(restored.messages, saved.messages);
    assert!(restored.messages[0].provider_metadata.is_empty());
    NautermDatabase::ensure_schema(&mut database.connection).unwrap();
}

#[test]
fn ai_message_provider_metadata_requires_a_json_object() {
    let mut database = NautermDatabase::open_in_memory().unwrap();
    database.save_ai_conversation(&conversation()).unwrap();
    for invalid in ["[]", "null", "1", "not-json"] {
        assert!(database
            .connection
            .execute(
                "UPDATE ai_messages SET provider_metadata = ?",
                params![invalid]
            )
            .is_err());
    }
}

#[test]
fn preview_schema_five_migrates_to_shared_schema() {
    let mut database = NautermDatabase::open_in_memory().unwrap();
    let saved = database.save_ai_conversation(&conversation()).unwrap();
    database
        .connection
        .execute_batch(
            r#"ALTER TABLE groups DROP COLUMN dark_theme_id;
        ALTER TABLE groups DROP COLUMN telnet_dark_theme_id;
        ALTER TABLE hosts DROP COLUMN dark_theme_id;
        ALTER TABLE hosts DROP COLUMN telnet_dark_theme_id;
        ALTER TABLE hosts DROP COLUMN serial_port;
        ALTER TABLE hosts DROP COLUMN serial_baud_rate;
        ALTER TABLE hosts DROP COLUMN config;
        ALTER TABLE terminal_logs ADD COLUMN theme_id TEXT;
        ALTER TABLE ai_messages DROP COLUMN provider_metadata;
        ALTER TABLE ai_messages ADD COLUMN provider_metadata TEXT;
        UPDATE ai_messages SET provider_metadata =
            '{"google_parts":[{"text":"Checking.","thoughtSignature":"signed"}]}';
        PRAGMA user_version = 5;"#,
        )
        .unwrap();

    NautermDatabase::ensure_schema(&mut database.connection).unwrap();
    assert_eq!(database.schema_version().unwrap(), SCHEMA_VERSION);
    let restored = database
        .get_ai_conversation(saved.uuid.as_deref().unwrap())
        .unwrap()
        .unwrap();
    assert_eq!(
        restored.messages[0].provider_metadata["google"]["parts"][0]["thoughtSignature"],
        "signed",
    );
    assert!(database.list_hosts(None).unwrap().is_empty());
    assert!(database.list_terminal_logs(None, None).unwrap().is_empty());
    assert!(database
        .connection
        .execute("UPDATE ai_messages SET provider_metadata = NULL", [])
        .is_err());
}

#[test]
fn stale_conversation_edits_cannot_overwrite_or_restore_history() {
    let mut db = NautermDatabase::open_in_memory().unwrap();
    let mut first = db
        .save_ai_conversation_checked(&conversation(), None)
        .unwrap()
        .unwrap();
    let id = first.uuid.clone().unwrap();
    let original = first.fingerprint().unwrap();
    first.messages[0].content = "Updated".into();
    let second = db
        .save_ai_conversation_checked(&first, Some(original))
        .unwrap()
        .unwrap();
    assert_ne!(original, second.fingerprint().unwrap());
    assert!(db
        .save_ai_conversation_checked(&first, None)
        .unwrap()
        .is_none());
    assert!(db
        .save_ai_conversation_checked(&first, Some(original))
        .unwrap()
        .is_none());
    assert!(!db.delete_ai_conversation_checked(&id, original).unwrap());
    assert_eq!(db.get_ai_conversation(&id).unwrap().as_ref(), Some(&second));
    let current = second.fingerprint().unwrap();
    assert!(db.delete_ai_conversation_checked(&id, current).unwrap());
    assert!(db
        .save_ai_conversation_checked(&second, Some(current))
        .unwrap()
        .is_none());
    assert!(db.get_ai_conversation(&id).unwrap().is_none());
}
