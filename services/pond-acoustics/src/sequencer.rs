use crate::json::JsonValue;
use crate::presets::SoundscapePreset;
use std::collections::BTreeMap;

#[derive(Debug, Clone)]
pub struct ChimeEvent {
    pub at_ms: u64,
    pub note: String,
    pub frequency_hz: f64,
    pub kind: &'static str,
    pub duration_ms: u64,
}

#[derive(Debug, Clone)]
pub struct SequencePlan {
    pub preset_slug: String,
    pub duration_seconds: u32,
    pub breath_cadence_seconds: u32,
    pub bpm: u32,
    pub event_count: usize,
    pub events: Vec<ChimeEvent>,
}

/// Build a deterministic timed chime & ripple sequence for a breath cadence.
pub fn plan_sequence(
    preset: &SoundscapePreset,
    duration_seconds: u32,
    breath_cadence_seconds: u32,
) -> SequencePlan {
    let duration_seconds = duration_seconds.clamp(5, 1800);
    let breath = breath_cadence_seconds.clamp(4, 30);
    let beat_ms = (60_000u64 / u64::from(preset.bpm.max(1))).max(200);
    let breath_ms = u64::from(breath) * 1000;
    let total_ms = u64::from(duration_seconds) * 1000;

    let mut events = Vec::new();
    let mut t = 120u64;
    let mut step = 0usize;
    while t < total_ms {
        let note = &preset.notes[step % preset.notes.len()];
        let kind = if t % breath_ms < beat_ms {
            "breath-chime"
        } else if step % 4 == 0 {
            "ripple"
        } else {
            "lotus-chime"
        };
        let duration_ms = if kind == "ripple" {
            (beat_ms * 2).min(1800)
        } else {
            ((beat_ms as f64) * 1.4) as u64
        };
        events.push(ChimeEvent {
            at_ms: t,
            note: note.name.to_string(),
            frequency_hz: note.frequency_hz,
            kind,
            duration_ms,
        });
        step += 1;
        let advance = match step % 5 {
            0 => beat_ms,
            1 => (beat_ms * 3) / 2,
            2 => (beat_ms * 3) / 4,
            3 => beat_ms * 2,
            _ => (beat_ms * 5) / 4,
        };
        t = t.saturating_add(advance.max(150));
    }

    SequencePlan {
        preset_slug: preset.slug.to_string(),
        duration_seconds,
        breath_cadence_seconds: breath,
        bpm: preset.bpm,
        event_count: events.len(),
        events,
    }
}

impl SequencePlan {
    pub fn to_json(&self) -> JsonValue {
        let mut obj = BTreeMap::new();
        obj.insert(
            "preset_slug".into(),
            JsonValue::String(self.preset_slug.clone()),
        );
        obj.insert(
            "duration_seconds".into(),
            JsonValue::Number(self.duration_seconds as f64),
        );
        obj.insert(
            "breath_cadence_seconds".into(),
            JsonValue::Number(self.breath_cadence_seconds as f64),
        );
        obj.insert("bpm".into(), JsonValue::Number(self.bpm as f64));
        obj.insert(
            "event_count".into(),
            JsonValue::Number(self.event_count as f64),
        );
        let events = self
            .events
            .iter()
            .map(|e| {
                let mut m = BTreeMap::new();
                m.insert("at_ms".into(), JsonValue::Number(e.at_ms as f64));
                m.insert("note".into(), JsonValue::String(e.note.clone()));
                m.insert("frequency_hz".into(), JsonValue::Number(e.frequency_hz));
                m.insert("kind".into(), JsonValue::String(e.kind.into()));
                m.insert(
                    "duration_ms".into(),
                    JsonValue::Number(e.duration_ms as f64),
                );
                JsonValue::Object(m)
            })
            .collect();
        obj.insert("events".into(), JsonValue::Array(events));
        JsonValue::Object(obj)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::presets::find_preset;

    #[test]
    fn sequence_math_is_deterministic() {
        let preset = find_preset("twilight-bells").expect("preset");
        let a = plan_sequence(preset, 30, 12);
        let b = plan_sequence(preset, 30, 12);
        assert_eq!(a.event_count, b.event_count);
        assert!(!a.events.is_empty());
        assert_eq!(a.events[0].at_ms, b.events[0].at_ms);
        assert_eq!(a.events[0].note, b.events[0].note);
        assert!(a.events.last().unwrap().at_ms < 30_000);
        for e in &a.events {
            assert!(e.frequency_hz > 0.0);
            assert!(e.duration_ms > 0);
        }
    }

    #[test]
    fn clamps_extreme_inputs() {
        let preset = find_preset("koi-lantern").expect("preset");
        let short = plan_sequence(preset, 1, 1);
        assert_eq!(short.duration_seconds, 5);
        assert_eq!(short.breath_cadence_seconds, 4);
        let long = plan_sequence(preset, 99999, 999);
        assert_eq!(long.duration_seconds, 1800);
        assert_eq!(long.breath_cadence_seconds, 30);
    }
}
