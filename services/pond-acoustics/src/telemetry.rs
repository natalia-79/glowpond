use crate::json::JsonValue;
use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone)]
pub struct ListeningSession {
    pub id: String,
    pub preset_slug: String,
    pub duration_seconds: u32,
    pub completed: bool,
    pub started_at_unix: u64,
    pub notes: String,
}

#[derive(Debug, Default, Clone)]
pub struct TelemetrySnapshot {
    pub total_sessions: u64,
    pub completed_sessions: u64,
    pub total_listen_seconds: u64,
    pub preset_counts: BTreeMap<String, u64>,
}

#[derive(Debug)]
pub struct TelemetryStore {
    inner: Mutex<Inner>,
    journal_path: Option<PathBuf>,
}

#[derive(Debug, Default)]
struct Inner {
    sessions: Vec<ListeningSession>,
    next_id: u64,
}

impl TelemetryStore {
    pub fn new(journal_path: Option<PathBuf>) -> Arc<Self> {
        let store = Arc::new(Self {
            inner: Mutex::new(Inner::default()),
            journal_path: journal_path.clone(),
        });
        if let Some(path) = journal_path {
            let _ = store.load_journal(&path);
        }
        store
    }

    fn load_journal(&self, path: &Path) -> Result<(), String> {
        if !path.exists() {
            return Ok(());
        }
        let file = File::open(path).map_err(|e| e.to_string())?;
        let reader = BufReader::new(file);
        let mut inner = self.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        for line in reader.lines() {
            let line = line.map_err(|e| e.to_string())?;
            if line.trim().is_empty() {
                continue;
            }
            if let Ok(val) = crate::json::parse_json(&line) {
                if let Some(obj) = val.as_object() {
                    let session = ListeningSession {
                        id: obj
                            .get("id")
                            .and_then(JsonValue::as_str)
                            .unwrap_or("")
                            .to_string(),
                        preset_slug: obj
                            .get("preset_slug")
                            .and_then(JsonValue::as_str)
                            .unwrap_or("")
                            .to_string(),
                        duration_seconds: obj
                            .get("duration_seconds")
                            .and_then(JsonValue::as_u64)
                            .unwrap_or(0) as u32,
                        completed: obj
                            .get("completed")
                            .and_then(JsonValue::as_bool)
                            .unwrap_or(false),
                        started_at_unix: obj
                            .get("started_at_unix")
                            .and_then(JsonValue::as_u64)
                            .unwrap_or(0),
                        notes: obj
                            .get("notes")
                            .and_then(JsonValue::as_str)
                            .unwrap_or("")
                            .to_string(),
                    };
                    if !session.id.is_empty() && !session.preset_slug.is_empty() {
                        if let Ok(n) = session.id.trim_start_matches("sess-").parse::<u64>() {
                            if n >= inner.next_id {
                                inner.next_id = n + 1;
                            }
                        }
                        inner.sessions.push(session);
                    }
                }
            }
        }
        Ok(())
    }

    fn append_journal(&self, session: &ListeningSession) {
        let Some(path) = &self.journal_path else {
            return;
        };
        if let Some(parent) = path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(path) {
            let _ = writeln!(file, "{}", session_to_json(session).to_json_string());
        }
    }

    pub fn record_session(
        &self,
        preset_slug: &str,
        duration_seconds: u32,
        completed: bool,
        notes: &str,
    ) -> Result<ListeningSession, String> {
        let slug = preset_slug.trim();
        if slug.is_empty() || slug.len() > 40 {
            return Err("preset_slug must be 1..=40 characters".into());
        }
        if crate::presets::find_preset(slug).is_none() {
            return Err(format!("unknown preset: {slug}"));
        }
        let duration_seconds = duration_seconds.clamp(1, 7200);
        let notes = notes.chars().take(160).collect::<String>();
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);

        let mut inner = self.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        let id = format!("sess-{}", inner.next_id);
        inner.next_id += 1;
        let session = ListeningSession {
            id,
            preset_slug: slug.to_string(),
            duration_seconds,
            completed,
            started_at_unix: now,
            notes,
        };
        inner.sessions.push(session.clone());
        drop(inner);
        self.append_journal(&session);
        Ok(session)
    }

    pub fn snapshot(&self) -> Result<TelemetrySnapshot, String> {
        let inner = self.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        let mut snap = TelemetrySnapshot::default();
        for s in &inner.sessions {
            snap.total_sessions += 1;
            if s.completed {
                snap.completed_sessions += 1;
            }
            snap.total_listen_seconds += u64::from(s.duration_seconds);
            *snap.preset_counts.entry(s.preset_slug.clone()).or_insert(0) += 1;
        }
        Ok(snap)
    }

    pub fn recent_sessions(&self, limit: usize) -> Result<Vec<ListeningSession>, String> {
        let inner = self.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        let take = limit.min(inner.sessions.len());
        Ok(inner.sessions[inner.sessions.len() - take..].to_vec())
    }
}

fn session_to_json(s: &ListeningSession) -> JsonValue {
    let mut m = BTreeMap::new();
    m.insert("id".into(), JsonValue::String(s.id.clone()));
    m.insert("preset_slug".into(), JsonValue::String(s.preset_slug.clone()));
    m.insert(
        "duration_seconds".into(),
        JsonValue::Number(s.duration_seconds as f64),
    );
    m.insert("completed".into(), JsonValue::Bool(s.completed));
    m.insert(
        "started_at_unix".into(),
        JsonValue::Number(s.started_at_unix as f64),
    );
    m.insert("notes".into(), JsonValue::String(s.notes.clone()));
    JsonValue::Object(m)
}

impl TelemetrySnapshot {
    pub fn to_json(&self) -> JsonValue {
        let mut obj = BTreeMap::new();
        obj.insert(
            "total_sessions".into(),
            JsonValue::Number(self.total_sessions as f64),
        );
        obj.insert(
            "completed_sessions".into(),
            JsonValue::Number(self.completed_sessions as f64),
        );
        obj.insert(
            "total_listen_seconds".into(),
            JsonValue::Number(self.total_listen_seconds as f64),
        );
        let mut presets = BTreeMap::new();
        for (k, v) in &self.preset_counts {
            presets.insert(k.clone(), JsonValue::Number(*v as f64));
        }
        obj.insert("preset_popularity".into(), JsonValue::Object(presets));
        JsonValue::Object(obj)
    }
}

pub fn session_json(s: &ListeningSession) -> JsonValue {
    session_to_json(s)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;

    #[test]
    fn telemetry_aggregation() {
        let store = TelemetryStore::new(None);
        store
            .record_session("morning-mist", 120, true, "soft dawn")
            .unwrap();
        store
            .record_session("morning-mist", 60, false, "")
            .unwrap();
        store
            .record_session("koi-lantern", 90, true, "lantern glow")
            .unwrap();
        let snap = store.snapshot().unwrap();
        assert_eq!(snap.total_sessions, 3);
        assert_eq!(snap.completed_sessions, 2);
        assert_eq!(snap.total_listen_seconds, 270);
        assert_eq!(snap.preset_counts.get("morning-mist"), Some(&2));
        assert_eq!(snap.preset_counts.get("koi-lantern"), Some(&1));
        assert!(store.record_session("nope", 10, true, "").is_err());
    }

    #[test]
    fn journal_round_trip() {
        let dir = env::temp_dir().join(format!("glowpond-acoustics-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let path = dir.join("sessions.jsonl");
        let _ = std::fs::remove_file(&path);
        {
            let store = TelemetryStore::new(Some(path.clone()));
            store
                .record_session("rain-on-lilypad", 45, true, "rain")
                .unwrap();
        }
        let reloaded = TelemetryStore::new(Some(path));
        let snap = reloaded.snapshot().unwrap();
        assert_eq!(snap.total_sessions, 1);
        assert_eq!(snap.preset_counts.get("rain-on-lilypad"), Some(&1));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
