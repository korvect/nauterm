//! The database and sync snapshots store one JSON object. Both desktop clients
//! still see the same typed fields and an extension map without duplicate keys.
use super::*;

pub(crate) const FIELDS: &[(&str, &[&str])] = &[
    ("theme_id", &["theme", "light"]),
    ("dark_theme_id", &["theme", "dark"]),
    ("telnet_theme_id", &["telnet", "theme", "light"]),
    ("telnet_dark_theme_id", &["telnet", "theme", "dark"]),
    ("encoding", &["ssh", "encoding"]),
    ("telnet_encoding", &["telnet", "encoding"]),
    ("mosh_enabled", &["ssh", "mosh", "enabled"]),
    ("mosh_server_command", &["ssh", "mosh", "server_command"]),
    ("environment_variables", &["environment_variables"]),
];

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
pub(super) struct Options {
    pub theme_id: Option<String>,
    pub dark_theme_id: Option<String>,
    pub telnet_theme_id: Option<String>,
    pub telnet_dark_theme_id: Option<String>,
    pub encoding: Option<String>,
    pub telnet_encoding: Option<String>,
    pub mosh_enabled: Option<bool>,
    pub mosh_server_command: Option<String>,
    pub environment_variables: Vec<HostEnvironmentVariable>,
}

fn invalid(error: serde_json::Error) -> rusqlite::Error {
    rusqlite::Error::FromSqlConversionFailure(0, Type::Text, Box::new(error))
}

// Replace just one leaf, keeping siblings such as ssh.jump_hosts and any
// unknown options. Absent settings inherit; an explicit false must survive.
fn replace(
    object: &mut Map<String, Value>,
    path: &[&str],
    value: Value,
) -> rusqlite::Result<Option<Value>> {
    let key = path[0];
    if path.len() == 1 {
        return Ok(if value.is_null() {
            object.remove(key)
        } else {
            object.insert(key.into(), value)
        });
    }
    if value.is_null() && !object.contains_key(key) {
        return Ok(None);
    }
    let child = object
        .entry(key)
        .or_insert_with(|| json!({}))
        .as_object_mut()
        .ok_or_else(|| {
            rusqlite::Error::InvalidParameterName(format!(
                "Expected an object at {key} in connection config"
            ))
        })?;
    let previous = replace(child, &path[1..], value)?;
    if previous.is_some() && child.is_empty() {
        object.remove(key);
    }
    Ok(previous)
}

impl Options {
    fn normalize(&mut self) {
        self.encoding = normalize_optional_host_encoding(self.encoding.as_deref());
        self.telnet_encoding = normalize_optional_host_encoding(self.telnet_encoding.as_deref());
        self.mosh_server_command =
            normalize_optional_mosh_server_command(self.mosh_server_command.as_deref());
        self.environment_variables
            .retain(|v| !v.variable.trim().is_empty());
    }

    pub(super) fn encode(mut self, mut config: Map<String, Value>) -> rusqlite::Result<String> {
        self.normalize();
        let mut fields = serde_json::to_value(self).map_err(invalid)?;
        if fields["environment_variables"]
            .as_array()
            .is_some_and(Vec::is_empty)
        {
            fields["environment_variables"] = Value::Null;
        }
        for &(name, path) in FIELDS {
            replace(&mut config, path, fields[name].take())?;
        }
        Ok(Value::Object(config).to_string())
    }
}

pub(super) fn read(row: &Row<'_>) -> rusqlite::Result<(Options, Map<String, Value>)> {
    decode(&row.get::<_, String>("config")?)
}

pub(crate) fn validate(text: &str) -> rusqlite::Result<()> {
    decode(text).map(|_| ())
}

fn decode(text: &str) -> rusqlite::Result<(Options, Map<String, Value>)> {
    let mut config = serde_json::from_str(text).map_err(invalid)?;
    let mut fields = Map::new();
    for &(name, path) in FIELDS {
        if let Some(value) = replace(&mut config, path, Value::Null)? {
            fields.insert(name.into(), value);
        }
    }
    let mut options: Options = serde_json::from_value(Value::Object(fields)).map_err(invalid)?;
    options.normalize();
    Ok((options, config))
}

// Both legacy SQLite rows and decrypted snapshots use integer booleans and
// JSON-encoded text for environment variables. Missing dark theme columns
// in old snapshots must preserve local overrides, unlike explicit nulls.
pub(crate) fn upgrade(
    base: &str,
    fields: &Map<String, Value>,
    version: i32,
) -> rusqlite::Result<String> {
    let mut config = serde_json::from_str(base).map_err(invalid)?;
    for &(name, path) in FIELDS {
        if name.ends_with("dark_theme_id")
            && (version < 5 || (version == 5 && !fields.contains_key(name)))
        {
            continue;
        }
        let value = match (name, fields.get(name)) {
            (_, Some(Value::Null)) => Value::Null,
            ("environment_variables", Some(Value::String(text))) => {
                Value::Array(serde_json::from_str(text).map_err(invalid)?)
            }
            ("mosh_enabled", Some(value)) if value == 0 || value == 1 => Value::Bool(value == 1),
            ("mosh_enabled" | "environment_variables", _) => {
                return Err(rusqlite::Error::InvalidParameterName(format!(
                    "Invalid legacy {name}"
                )))
            }
            (_, Some(value @ Value::String(_))) => value.clone(),
            _ => {
                return Err(rusqlite::Error::InvalidParameterName(format!(
                    "Missing or invalid legacy {name}"
                )))
            }
        };
        replace(&mut config, path, value)?;
    }
    Ok(Value::Object(config).to_string())
}
