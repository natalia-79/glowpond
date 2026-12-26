use crate::json::JsonValue;
use std::collections::BTreeMap;

#[derive(Debug, Clone)]
pub struct NoteSpec {
    pub name: &'static str,
    pub frequency_hz: f64,
}

#[derive(Debug, Clone)]
pub struct SoundscapePreset {
    pub slug: &'static str,
    pub name: &'static str,
    pub scale: &'static str,
    pub notes: &'static [NoteSpec],
    pub bpm: u32,
    pub reverb_decay_s: f64,
    pub water_level: f64,
    pub chime_brightness: f64,
    pub mood_tags: &'static [&'static str],
    pub description: &'static str,
}

const MORNING_MIST_NOTES: &[NoteSpec] = &[
    NoteSpec { name: "C4", frequency_hz: 261.63 },
    NoteSpec { name: "D4", frequency_hz: 293.66 },
    NoteSpec { name: "E4", frequency_hz: 329.63 },
    NoteSpec { name: "G4", frequency_hz: 392.00 },
    NoteSpec { name: "A4", frequency_hz: 440.00 },
    NoteSpec { name: "C5", frequency_hz: 523.25 },
];

const KOI_LANTERN_NOTES: &[NoteSpec] = &[
    NoteSpec { name: "D4", frequency_hz: 293.66 },
    NoteSpec { name: "F4", frequency_hz: 349.23 },
    NoteSpec { name: "G4", frequency_hz: 392.00 },
    NoteSpec { name: "A4", frequency_hz: 440.00 },
    NoteSpec { name: "C5", frequency_hz: 523.25 },
    NoteSpec { name: "D5", frequency_hz: 587.33 },
];

const RAIN_LILYPAD_NOTES: &[NoteSpec] = &[
    NoteSpec { name: "G4", frequency_hz: 392.00 },
    NoteSpec { name: "A4", frequency_hz: 440.00 },
    NoteSpec { name: "B4", frequency_hz: 493.88 },
    NoteSpec { name: "D5", frequency_hz: 587.33 },
    NoteSpec { name: "E5", frequency_hz: 659.25 },
    NoteSpec { name: "G5", frequency_hz: 783.99 },
];

const TWILIGHT_BELLS_NOTES: &[NoteSpec] = &[
    NoteSpec { name: "A3", frequency_hz: 220.00 },
    NoteSpec { name: "C4", frequency_hz: 261.63 },
    NoteSpec { name: "D4", frequency_hz: 293.66 },
    NoteSpec { name: "E4", frequency_hz: 329.63 },
    NoteSpec { name: "G4", frequency_hz: 392.00 },
    NoteSpec { name: "A4", frequency_hz: 440.00 },
];

static PRESETS: &[SoundscapePreset] = &[
    SoundscapePreset {
        slug: "morning-mist",
        name: "Morning Mist",
        scale: "C Major Pentatonic",
        notes: MORNING_MIST_NOTES,
        bpm: 52,
        reverb_decay_s: 2.8,
        water_level: 0.22,
        chime_brightness: 0.45,
        mood_tags: &["mist", "dawn", "gentle", "lotus"],
        description: "Soft C-major pentatonic lotus chimes floating over slow early-morning pond ripples.",
    },
    SoundscapePreset {
        slug: "koi-lantern",
        name: "Koi Lantern",
        scale: "D Minor Pentatonic",
        notes: KOI_LANTERN_NOTES,
        bpm: 46,
        reverb_decay_s: 3.4,
        water_level: 0.18,
        chime_brightness: 0.35,
        mood_tags: &["dusk", "lantern", "warm", "unwinding"],
        description: "Warm amber bell overtones in D-minor pentatonic for quiet evening lantern reflections.",
    },
    SoundscapePreset {
        slug: "rain-on-lilypad",
        name: "Rain on Lilypad",
        scale: "G Major Pentatonic",
        notes: RAIN_LILYPAD_NOTES,
        bpm: 58,
        reverb_decay_s: 2.1,
        water_level: 0.36,
        chime_brightness: 0.55,
        mood_tags: &["rain", "lilypad", "steady", "focus"],
        description: "Light droplet-like high pentatonic chimes woven into a steady rain-on-water bed.",
    },
    SoundscapePreset {
        slug: "twilight-bells",
        name: "Twilight Bells",
        scale: "A Minor Pentatonic",
        notes: TWILIGHT_BELLS_NOTES,
        bpm: 42,
        reverb_decay_s: 4.2,
        water_level: 0.14,
        chime_brightness: 0.28,
        mood_tags: &["moonlit", "stillness", "evening", "deep-rest"],
        description: "Low resonant temple bells with long gentle decay for moonlit stillness.",
    },
];

pub fn all_presets() -> &'static [SoundscapePreset] {
    PRESETS
}

pub fn find_preset(slug: &str) -> Option<&'static SoundscapePreset> {
    let trimmed = slug.trim();
    PRESETS.iter().find(|p| p.slug == trimmed)
}

impl SoundscapePreset {
    pub fn to_json(&self) -> JsonValue {
        let mut obj = BTreeMap::new();
        obj.insert("slug".into(), JsonValue::String(self.slug.into()));
        obj.insert("name".into(), JsonValue::String(self.name.into()));
        obj.insert("scale".into(), JsonValue::String(self.scale.into()));
        obj.insert("bpm".into(), JsonValue::Number(self.bpm as f64));
        obj.insert(
            "reverb_decay_s".into(),
            JsonValue::Number(self.reverb_decay_s),
        );
        obj.insert("water_level".into(), JsonValue::Number(self.water_level));
        obj.insert(
            "chime_brightness".into(),
            JsonValue::Number(self.chime_brightness),
        );
        obj.insert(
            "description".into(),
            JsonValue::String(self.description.into()),
        );
        obj.insert(
            "mood_tags".into(),
            JsonValue::Array(
                self.mood_tags
                    .iter()
                    .map(|t| JsonValue::String((*t).into()))
                    .collect(),
            ),
        );
        obj.insert(
            "notes".into(),
            JsonValue::Array(
                self.notes
                    .iter()
                    .map(|n| {
                        let mut nm = BTreeMap::new();
                        nm.insert("name".into(), JsonValue::String(n.name.into()));
                        nm.insert("frequency_hz".into(), JsonValue::Number(n.frequency_hz));
                        JsonValue::Object(nm)
                    })
                    .collect(),
            ),
        );
        JsonValue::Object(obj)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preset_catalog_is_valid() {
        let presets = all_presets();
        assert_eq!(presets.len(), 4);
        for p in presets {
            assert!(!p.slug.is_empty());
            assert!(p.bpm >= 30 && p.bpm <= 90);
            assert!(p.reverb_decay_s > 0.0);
            assert!((0.0..=1.0).contains(&p.water_level));
            assert!(!p.notes.is_empty());
            assert!(find_preset(p.slug).is_some());
        }
        assert!(find_preset("unknown-preset").is_none());
    }
}
