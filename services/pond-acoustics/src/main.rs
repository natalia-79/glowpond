use pond_acoustics::http::{serve, AppState};
use pond_acoustics::presets::{all_presets, find_preset};
use pond_acoustics::sequencer::plan_sequence;
use pond_acoustics::synth::{acoustic_checksum, render_wav};
use pond_acoustics::telemetry::TelemetryStore;
use std::env;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::process;
use std::sync::Arc;

fn print_usage() {
    eprintln!(
        "GlowPond Pond Acoustics — pentatonic chime sequencer & sanctuary telemetry

Usage:
  pond-acoustics --serve [--port 8092] [--cors-origin URL] [--journal PATH]
  pond-acoustics --presets
  pond-acoustics --render-wav <preset> <output.wav> [--seconds N]
  pond-acoustics --plan <preset> <seconds> [--breath N]
  pond-acoustics --help
"
    );
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() || args.iter().any(|a| a == "--help" || a == "-h") {
        print_usage();
        if args.is_empty() {
            process::exit(1);
        }
        return;
    }

    if args.iter().any(|a| a == "--presets") {
        for p in all_presets() {
            println!(
                "{:<18}  {:>3} bpm  {}  tags={}",
                p.slug,
                p.bpm,
                p.scale,
                p.mood_tags.join(",")
            );
        }
        return;
    }

    if let Some(idx) = args.iter().position(|a| a == "--render-wav") {
        let slug = args.get(idx + 1).map(String::as_str).unwrap_or("");
        let out = args.get(idx + 2).map(String::as_str).unwrap_or("");
        if slug.is_empty() || out.is_empty() {
            eprintln!("--render-wav requires <preset> <output.wav>");
            process::exit(2);
        }
        let seconds = args
            .iter()
            .position(|a| a == "--seconds")
            .and_then(|i| args.get(i + 1))
            .and_then(|s| s.parse::<f64>().ok())
            .unwrap_or(2.0);
        let preset = match find_preset(slug) {
            Some(p) => p,
            None => {
                eprintln!("unknown preset: {slug}");
                process::exit(2);
            }
        };
        let wav = render_wav(preset, seconds);
        if let Err(err) = std::fs::write(out, &wav) {
            eprintln!("failed to write {out}: {err}");
            process::exit(1);
        }
        println!(
            "Wrote {} ({} bytes, checksum {})",
            out,
            wav.len(),
            acoustic_checksum(&wav)
        );
        return;
    }

    if let Some(idx) = args.iter().position(|a| a == "--plan") {
        let slug = args.get(idx + 1).map(String::as_str).unwrap_or("");
        let seconds = args
            .get(idx + 2)
            .and_then(|s| s.parse::<u32>().ok())
            .unwrap_or(60);
        if slug.is_empty() {
            eprintln!("--plan requires <preset> <seconds>");
            process::exit(2);
        }
        let breath = args
            .iter()
            .position(|a| a == "--breath")
            .and_then(|i| args.get(i + 1))
            .and_then(|s| s.parse::<u32>().ok())
            .unwrap_or(12);
        let preset = match find_preset(slug) {
            Some(p) => p,
            None => {
                eprintln!("unknown preset: {slug}");
                process::exit(2);
            }
        };
        let plan = plan_sequence(preset, seconds, breath);
        println!("{}", plan.to_json().to_json_string());
        return;
    }

    if args.iter().any(|a| a == "--serve") {
        let port = args
            .iter()
            .position(|a| a == "--port")
            .and_then(|i| args.get(i + 1))
            .and_then(|s| s.parse::<u16>().ok())
            .or_else(|| env::var("PORT").ok().and_then(|s| s.parse().ok()))
            .unwrap_or(8092);
        let cors = args
            .iter()
            .position(|a| a == "--cors-origin")
            .and_then(|i| args.get(i + 1).cloned())
            .or_else(|| env::var("CORS_ORIGIN").ok())
            .unwrap_or_else(|| "*".into());
        let journal = args
            .iter()
            .position(|a| a == "--journal")
            .and_then(|i| args.get(i + 1).map(PathBuf::from))
            .or_else(|| env::var("ACOUSTICS_JOURNAL").ok().map(PathBuf::from));

        let state = Arc::new(AppState {
            telemetry: TelemetryStore::new(journal),
            cors_origin: cors,
        });
        let addr = SocketAddr::from(([0, 0, 0, 0], port));
        eprintln!("pond-acoustics listening on http://0.0.0.0:{port}");
        if let Err(err) = serve(addr, state) {
            eprintln!("server error: {err}");
            process::exit(1);
        }
        return;
    }

    print_usage();
    process::exit(1);
}
