use crate::presets::SoundscapePreset;
use std::f64::consts::PI;

pub const SAMPLE_RATE: u32 = 22_050;
pub const CHANNELS: u16 = 1;
pub const BITS_PER_SAMPLE: u16 = 16;

/// Deterministic FNV-1a 32-bit hash used for acoustic checksums.
pub fn fnv1a32(data: &[u8]) -> u32 {
    let mut hash: u32 = 0x811c_9dc5;
    for &b in data {
        hash ^= u32::from(b);
        hash = hash.wrapping_mul(0x0100_0193);
    }
    hash
}

fn clamp_sample(v: f64) -> i16 {
    let scaled = (v * 32767.0).round();
    if scaled > 32767.0 {
        32767
    } else if scaled < -32768.0 {
        -32768
    } else {
        scaled as i16
    }
}

fn chime_envelope(t: f64, duration: f64, decay: f64) -> f64 {
    if t < 0.0 || t > duration {
        return 0.0;
    }
    let attack = 0.012_f64.min(duration * 0.15);
    let env = if t < attack {
        t / attack
    } else {
        (-(t - attack) / decay.max(0.05)).exp()
    };
    env
}

fn water_ripple(t: f64, level: f64, seed: u32) -> f64 {
    if level <= 0.0 {
        return 0.0;
    }
    let phase = ((seed % 97) as f64) * 0.017;
    let slow = (2.0 * PI * 0.37 * t + phase).sin() * 0.55;
    let drip = (2.0 * PI * 2.1 * t + phase * 1.7).sin() * 0.25;
    let hush = (2.0 * PI * 0.11 * t).sin() * 0.2;
    (slow + drip + hush) * level * 0.18
}

fn note_at(preset: &SoundscapePreset, index: usize) -> f64 {
    let notes = preset.notes;
    notes[index % notes.len()].frequency_hz
}

/// Synthesize mono 16-bit PCM samples for a soundscape preset.
pub fn synthesize_pcm(preset: &SoundscapePreset, seconds: f64) -> Vec<i16> {
    let seconds = seconds.clamp(0.25, 30.0);
    let total = (seconds * f64::from(SAMPLE_RATE)).round() as usize;
    let mut pcm = vec![0_i16; total];
    let beat = 60.0 / f64::from(preset.bpm);
    let chime_len = (beat * 1.65).min(2.4);
    let brightness = preset.chime_brightness.clamp(0.05, 1.0);
    let decay = preset.reverb_decay_s.max(0.4);

    // Deterministic chime schedule: every beat place a pentatonic step.
    let mut event = 0_usize;
    let mut t_event = 0.08_f64;
    while t_event < seconds {
        let fund = note_at(preset, event);
        let start = (t_event * f64::from(SAMPLE_RATE)).round() as isize;
        let frames = (chime_len * f64::from(SAMPLE_RATE)).round() as isize;
        for i in 0..frames {
            let idx = start + i;
            if idx < 0 || (idx as usize) >= total {
                continue;
            }
            let t = i as f64 / f64::from(SAMPLE_RATE);
            let env = chime_envelope(t, chime_len, decay * 0.55);
            let fund_w = (2.0 * PI * fund * t).sin();
            let harm2 = (2.0 * PI * fund * 2.0 * t).sin() * (0.32 * brightness);
            let harm3 = (2.0 * PI * fund * 3.0 * t).sin() * (0.12 * brightness);
            let sample = (fund_w + harm2 + harm3) * env * (0.42 + 0.28 * brightness);
            let existing = f64::from(pcm[idx as usize]) / 32767.0;
            pcm[idx as usize] = clamp_sample(existing + sample);
        }
        event += 1;
        // Mild deterministic step pattern across the pentatonic scale.
        let step = match event % 5 {
            0 => 1.0,
            1 => 1.5,
            2 => 0.75,
            3 => 2.0,
            _ => 1.25,
        };
        t_event += beat * step;
    }

    // Soft water-ripple bed across the full buffer.
    for (i, sample) in pcm.iter_mut().enumerate() {
        let t = i as f64 / f64::from(SAMPLE_RATE);
        let ripple = water_ripple(t, preset.water_level, (i as u32).wrapping_mul(2654435761));
        let existing = f64::from(*sample) / 32767.0;
        *sample = clamp_sample(existing + ripple);
    }

    pcm
}

/// Build a valid RIFF/WAVE file (PCM 16-bit mono) from PCM samples.
pub fn pcm_to_wav(pcm: &[i16]) -> Vec<u8> {
    let data_bytes = (pcm.len() * 2) as u32;
    let byte_rate = SAMPLE_RATE * u32::from(CHANNELS) * u32::from(BITS_PER_SAMPLE) / 8;
    let block_align = CHANNELS * BITS_PER_SAMPLE / 8;
    let chunk_size = 36 + data_bytes;

    let mut out = Vec::with_capacity(44 + pcm.len() * 2);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&chunk_size.to_le_bytes());
    out.extend_from_slice(b"WAVE");
    out.extend_from_slice(b"fmt ");
    out.extend_from_slice(&16u32.to_le_bytes()); // PCM fmt chunk size
    out.extend_from_slice(&1u16.to_le_bytes()); // audio format = PCM
    out.extend_from_slice(&CHANNELS.to_le_bytes());
    out.extend_from_slice(&SAMPLE_RATE.to_le_bytes());
    out.extend_from_slice(&byte_rate.to_le_bytes());
    out.extend_from_slice(&block_align.to_le_bytes());
    out.extend_from_slice(&BITS_PER_SAMPLE.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_bytes.to_le_bytes());
    for sample in pcm {
        out.extend_from_slice(&sample.to_le_bytes());
    }
    out
}

pub fn render_wav(preset: &SoundscapePreset, seconds: f64) -> Vec<u8> {
    let pcm = synthesize_pcm(preset, seconds);
    pcm_to_wav(&pcm)
}

pub fn acoustic_checksum(wav: &[u8]) -> String {
    format!("{:08x}", fnv1a32(wav))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::presets::find_preset;

    #[test]
    fn wav_header_and_pcm_integrity() {
        let preset = find_preset("morning-mist").expect("preset");
        let wav = render_wav(preset, 1.0);
        assert!(wav.len() > 44);
        assert_eq!(&wav[0..4], b"RIFF");
        assert_eq!(&wav[8..12], b"WAVE");
        assert_eq!(&wav[12..16], b"fmt ");
        assert_eq!(&wav[36..40], b"data");
        let data_size = u32::from_le_bytes(wav[40..44].try_into().unwrap()) as usize;
        assert_eq!(wav.len(), 44 + data_size);
        assert_eq!(data_size % 2, 0);
        // Ensure not all silence.
        let non_zero = wav[44..].chunks(2).any(|c| c != [0, 0]);
        assert!(non_zero, "expected non-silent PCM");
        let a = acoustic_checksum(&wav);
        let b = acoustic_checksum(&render_wav(preset, 1.0));
        assert_eq!(a, b, "synthesis must be deterministic");
    }

    #[test]
    fn all_presets_render() {
        for p in crate::presets::all_presets() {
            let wav = render_wav(p, 0.5);
            assert_eq!(&wav[0..4], b"RIFF");
            assert!(wav.len() > 1000);
        }
    }
}
