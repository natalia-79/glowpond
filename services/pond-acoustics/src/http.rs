use crate::json::{parse_json, JsonValue};
use crate::presets::{all_presets, find_preset};
use crate::sequencer::plan_sequence;
use crate::synth::{acoustic_checksum, render_wav};
use crate::telemetry::{session_json, TelemetryStore};
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

pub struct AppState {
    pub telemetry: Arc<TelemetryStore>,
    pub cors_origin: String,
}

pub fn serve(addr: SocketAddr, state: Arc<AppState>) -> std::io::Result<()> {
    let listener = TcpListener::bind(addr)?;
    listener.set_nonblocking(false)?;
    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                let state = Arc::clone(&state);
                thread::spawn(move || {
                    if let Err(err) = handle_connection(stream, &state) {
                        eprintln!("pond-acoustics request error: {err}");
                    }
                });
            }
            Err(err) => {
                eprintln!("pond-acoustics accept error: {err}");
            }
        }
    }
    Ok(())
}

/// Bind an ephemeral port for integration tests.
pub fn bind_ephemeral(state: Arc<AppState>) -> std::io::Result<(SocketAddr, thread::JoinHandle<()>)> {
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let addr = listener.local_addr()?;
    let handle = thread::spawn(move || {
        for stream in listener.incoming() {
            match stream {
                Ok(stream) => {
                    let state = Arc::clone(&state);
                    thread::spawn(move || {
                        let _ = handle_connection(stream, &state);
                    });
                }
                Err(_) => break,
            }
        }
    });
    // Give the accept loop a moment to start.
    thread::sleep(Duration::from_millis(20));
    Ok((addr, handle))
}

fn handle_connection(mut stream: TcpStream, state: &AppState) -> std::io::Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    stream.set_write_timeout(Some(Duration::from_secs(5)))?;

    let mut buf = vec![0u8; 16_384];
    let n = stream.read(&mut buf)?;
    if n == 0 {
        return Ok(());
    }
    let raw = String::from_utf8_lossy(&buf[..n]);
    let (method, path, headers, body) = match parse_request(&raw) {
        Ok(parts) => parts,
        Err(msg) => {
            return write_json_response(
                &mut stream,
                400,
                &error_json(&msg),
                &state.cors_origin,
                &[],
            );
        }
    };

    let path_only = path.split('?').next().unwrap_or(&path);

    match (method.as_str(), path_only) {
        ("GET", "/healthz") | ("GET", "/readyz") => {
            let mut obj = BTreeMap::new();
            obj.insert("status".into(), JsonValue::String("ok".into()));
            obj.insert("service".into(), JsonValue::String("pond-acoustics".into()));
            write_json_response(
                &mut stream,
                200,
                &JsonValue::Object(obj),
                &state.cors_origin,
                &[],
            )
        }
        ("GET", "/api/v1/presets") => {
            let list = all_presets()
                .iter()
                .map(|p| p.to_json())
                .collect::<Vec<_>>();
            let mut obj = BTreeMap::new();
            obj.insert("count".into(), JsonValue::Number(list.len() as f64));
            obj.insert("presets".into(), JsonValue::Array(list));
            write_json_response(
                &mut stream,
                200,
                &JsonValue::Object(obj),
                &state.cors_origin,
                &[],
            )
        }
        ("GET", p) if p.starts_with("/api/v1/presets/") && p.ends_with("/preview.wav") => {
            let middle = &p["/api/v1/presets/".len()..p.len() - "/preview.wav".len()];
            let slug = middle.trim_matches('/');
            match find_preset(slug) {
                Some(preset) => {
                    let seconds = query_f64(&path, "seconds").unwrap_or(2.0).clamp(0.5, 8.0);
                    let wav = render_wav(preset, seconds);
                    let checksum = acoustic_checksum(&wav);
                    write_binary_response(
                        &mut stream,
                        200,
                        "audio/wav",
                        &wav,
                        &state.cors_origin,
                        &[("X-Acoustic-Checksum", &checksum), ("X-Preset-Slug", preset.slug)],
                    )
                }
                None => write_json_response(
                    &mut stream,
                    404,
                    &error_json(&format!("unknown preset: {slug}")),
                    &state.cors_origin,
                    &[],
                ),
            }
        }
        ("POST", "/api/v1/sequences/plan") => {
            let payload = parse_json(&body).unwrap_or(JsonValue::Object(BTreeMap::new()));
            let obj = payload.as_object();
            let slug = obj
                .and_then(|m| m.get("preset"))
                .and_then(JsonValue::as_str)
                .or_else(|| obj.and_then(|m| m.get("preset_slug")).and_then(JsonValue::as_str))
                .unwrap_or("morning-mist");
            let duration = obj
                .and_then(|m| m.get("duration_seconds"))
                .and_then(JsonValue::as_u64)
                .unwrap_or(60) as u32;
            let breath = obj
                .and_then(|m| m.get("breath_cadence_seconds"))
                .and_then(JsonValue::as_u64)
                .unwrap_or(12) as u32;
            match find_preset(slug) {
                Some(preset) => {
                    let plan = plan_sequence(preset, duration, breath);
                    write_json_response(
                        &mut stream,
                        200,
                        &plan.to_json(),
                        &state.cors_origin,
                        &[],
                    )
                }
                None => write_json_response(
                    &mut stream,
                    404,
                    &error_json(&format!("unknown preset: {slug}")),
                    &state.cors_origin,
                    &[],
                ),
            }
        }
        ("GET", "/api/v1/telemetry") => {
            match state.telemetry.snapshot() {
                Ok(snap) => {
                    let mut obj = snap.to_json().as_object().cloned().unwrap_or_default();
                    let recent = state
                        .telemetry
                        .recent_sessions(8)
                        .unwrap_or_default()
                        .into_iter()
                        .map(|s| session_json(&s))
                        .collect::<Vec<_>>();
                    obj.insert("recent_sessions".into(), JsonValue::Array(recent));
                    write_json_response(
                        &mut stream,
                        200,
                        &JsonValue::Object(obj),
                        &state.cors_origin,
                        &[],
                    )
                }
                Err(err) => write_json_response(
                    &mut stream,
                    500,
                    &error_json(&err),
                    &state.cors_origin,
                    &[],
                ),
            }
        }
        ("POST", "/api/v1/telemetry/sessions") => {
            let payload = match parse_json(&body) {
                Ok(v) => v,
                Err(err) => {
                    return write_json_response(
                        &mut stream,
                        400,
                        &error_json(&err.to_string()),
                        &state.cors_origin,
                        &[],
                    );
                }
            };
            let obj = payload.as_object();
            let slug = obj
                .and_then(|m| m.get("preset_slug"))
                .and_then(JsonValue::as_str)
                .or_else(|| obj.and_then(|m| m.get("preset")).and_then(JsonValue::as_str))
                .unwrap_or("");
            let duration = obj
                .and_then(|m| m.get("duration_seconds"))
                .and_then(JsonValue::as_u64)
                .unwrap_or(60) as u32;
            let completed = obj
                .and_then(|m| m.get("completed"))
                .and_then(JsonValue::as_bool)
                .unwrap_or(true);
            let notes = obj
                .and_then(|m| m.get("notes"))
                .and_then(JsonValue::as_str)
                .unwrap_or("");
            match state
                .telemetry
                .record_session(slug, duration, completed, notes)
            {
                Ok(session) => write_json_response(
                    &mut stream,
                    201,
                    &session_json(&session),
                    &state.cors_origin,
                    &[],
                ),
                Err(err) => write_json_response(
                    &mut stream,
                    400,
                    &error_json(&err),
                    &state.cors_origin,
                    &[],
                ),
            }
        }
        ("OPTIONS", _) => write_empty_response(&mut stream, 204, &state.cors_origin, &headers),
        _ => write_json_response(
            &mut stream,
            404,
            &error_json("not found"),
            &state.cors_origin,
            &[],
        ),
    }
}

fn query_f64(path: &str, key: &str) -> Option<f64> {
    let q = path.split('?').nth(1)?;
    for pair in q.split('&') {
        let mut it = pair.splitn(2, '=');
        let k = it.next()?;
        let v = it.next().unwrap_or("");
        if k == key {
            return v.parse().ok();
        }
    }
    None
}

fn parse_request(raw: &str) -> Result<(String, String, Vec<(String, String)>, String), String> {
    let sep = format!("{}{}{}{}", chr_cr(), chr_lf(), chr_cr(), chr_lf());
    let (head, body) = match raw.split_once(&sep) {
        Some(parts) => parts,
        None => {
            // Fallback: maybe only LF (should not happen for clients we write)
            let sep_lf = format!("{}{}", chr_lf(), chr_lf());
            match raw.split_once(&sep_lf) {
                Some((h, b)) => (h, b),
                None => (raw, ""),
            }
        }
    };
    let mut lines = head.lines();
    let request_line = lines.next().ok_or_else(|| "missing request line".to_string())?;
    let mut rl = request_line.split_whitespace();
    let method = rl.next().ok_or_else(|| "missing method".to_string())?.to_string();
    let path = rl.next().ok_or_else(|| "missing path".to_string())?.to_string();
    let mut headers = Vec::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.push((k.trim().to_ascii_lowercase(), v.trim().to_string()));
        }
    }
    Ok((method, path, headers, body.to_string()))
}

fn error_json(msg: &str) -> JsonValue {
    let mut m = BTreeMap::new();
    m.insert("error".into(), JsonValue::String(msg.to_string()));
    JsonValue::Object(m)
}

fn write_json_response(
    stream: &mut TcpStream,
    status: u16,
    body: &JsonValue,
    cors_origin: &str,
    extra: &[(&str, &str)],
) -> std::io::Result<()> {
    let payload = body.to_json_string();
    write_raw(
        stream,
        status,
        "application/json; charset=utf-8",
        payload.as_bytes(),
        cors_origin,
        extra,
    )
}

fn write_binary_response(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
    cors_origin: &str,
    extra: &[(&str, &str)],
) -> std::io::Result<()> {
    write_raw(stream, status, content_type, body, cors_origin, extra)
}

fn write_empty_response(
    stream: &mut TcpStream,
    status: u16,
    cors_origin: &str,
    _headers: &[(String, String)],
) -> std::io::Result<()> {
    write_raw(stream, status, "text/plain", b"", cors_origin, &[])
}

fn status_text(code: u16) -> &'static str {
    match code {
        200 => "OK",
        201 => "Created",
        204 => "No Content",
        400 => "Bad Request",
        404 => "Not Found",
        500 => "Internal Server Error",
        _ => "OK",
    }
}

fn write_raw(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
    cors_origin: &str,
    extra: &[(&str, &str)],
) -> std::io::Result<()> {
    let origin = if cors_origin.is_empty() { "*" } else { cors_origin };
    let mut head = String::new();
    head.push_str(&format!("HTTP/1.1 {} {}", status, status_text(status)));
    head.push(chr_cr());
    head.push(chr_lf());
    head.push_str(&format!("Content-Type: {}", content_type));
    head.push(chr_cr());
    head.push(chr_lf());
    head.push_str(&format!("Content-Length: {}", body.len()));
    head.push(chr_cr());
    head.push(chr_lf());
    head.push_str("Connection: close");
    head.push(chr_cr());
    head.push(chr_lf());
    head.push_str(&format!("Access-Control-Allow-Origin: {}", origin));
    head.push(chr_cr());
    head.push(chr_lf());
    head.push_str("Access-Control-Allow-Methods: GET, POST, OPTIONS");
    head.push(chr_cr());
    head.push(chr_lf());
    head.push_str("Access-Control-Allow-Headers: Content-Type");
    head.push(chr_cr());
    head.push(chr_lf());
    head.push_str("Access-Control-Expose-Headers: X-Acoustic-Checksum, X-Preset-Slug");
    head.push(chr_cr());
    head.push(chr_lf());
    for (k, v) in extra {
        head.push_str(k);
        head.push_str(": ");
        head.push_str(v);
        head.push(chr_cr());
        head.push(chr_lf());
    }
    head.push(chr_cr());
    head.push(chr_lf());
    stream.write_all(head.as_bytes())?;
    stream.write_all(body)?;
    stream.flush()
}

fn chr_cr() -> char { char::from_u32(0x0D).unwrap() }
fn chr_lf() -> char { char::from_u32(0x0A).unwrap() }

/// Minimal HTTP client helper for integration tests.
pub fn http_exchange(
    addr: SocketAddr,
    method: &str,
    path: &str,
    body: Option<&str>,
) -> std::io::Result<(u16, BTreeMap<String, String>, Vec<u8>)> {
    let mut stream = TcpStream::connect(addr)?;
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    stream.set_write_timeout(Some(Duration::from_secs(5)))?;
    let payload = body.unwrap_or("");
    let mut req = String::new();
    req.push_str(&format!("{} {} HTTP/1.1", method, path));
    req.push(chr_cr());
    req.push(chr_lf());
    req.push_str("Host: localhost");
    req.push(chr_cr());
    req.push(chr_lf());
    req.push_str("Content-Type: application/json");
    req.push(chr_cr());
    req.push(chr_lf());
    req.push_str(&format!("Content-Length: {}", payload.len()));
    req.push(chr_cr());
    req.push(chr_lf());
    req.push_str("Connection: close");
    req.push(chr_cr());
    req.push(chr_lf());
    req.push(chr_cr());
    req.push(chr_lf());
    req.push_str(payload);
    stream.write_all(req.as_bytes())?;
    let mut buf = Vec::new();
    stream.read_to_end(&mut buf)?;
    let sep = [0x0Du8, 0x0A, 0x0D, 0x0A];
    let head_end = buf
        .windows(4)
        .position(|w| w == sep)
        .ok_or_else(|| std::io::Error::new(std::io::ErrorKind::InvalidData, "bad response"))?;
    let head = std::str::from_utf8(&buf[..head_end])
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
    let mut lines = head.lines();
    let status_line = lines.next().unwrap_or("");
    let status: u16 = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(0);
    let mut headers = BTreeMap::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.insert(k.trim().to_ascii_lowercase(), v.trim().to_string());
        }
    }
    let body_bytes = buf[head_end + 4..].to_vec();
    Ok((status, headers, body_bytes))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::json::parse_json;

    #[test]
    fn live_http_integration() {
        let state = Arc::new(AppState {
            telemetry: TelemetryStore::new(None),
            cors_origin: "*".into(),
        });
        let (addr, _handle) = bind_ephemeral(Arc::clone(&state)).expect("bind");

        let (status, _, body) = http_exchange(addr, "GET", "/healthz", None).expect("health");
        assert_eq!(status, 200);
        let health = parse_json(&String::from_utf8_lossy(&body)).unwrap();
        assert_eq!(
            health.as_object().unwrap().get("status").and_then(JsonValue::as_str),
            Some("ok")
        );

        let (status, _, body) =
            http_exchange(addr, "GET", "/api/v1/presets", None).expect("presets");
        assert_eq!(status, 200);
        let presets = parse_json(&String::from_utf8_lossy(&body)).unwrap();
        assert_eq!(
            presets
                .as_object()
                .unwrap()
                .get("count")
                .and_then(JsonValue::as_u64),
            Some(4)
        );

        let (status, headers, body) = http_exchange(
            addr,
            "GET",
            "/api/v1/presets/morning-mist/preview.wav?seconds=1",
            None,
        )
        .expect("wav");
        assert_eq!(status, 200);
        assert_eq!(headers.get("content-type").map(String::as_str), Some("audio/wav"));
        assert!(headers.contains_key("x-acoustic-checksum"));
        assert_eq!(&body[0..4], b"RIFF");

        let plan_body = r#"{"preset":"koi-lantern","duration_seconds":45,"breath_cadence_seconds":10}"#;
        let (status, _, body) =
            http_exchange(addr, "POST", "/api/v1/sequences/plan", Some(plan_body))
                .expect("plan");
        assert_eq!(status, 200);
        let plan = parse_json(&String::from_utf8_lossy(&body)).unwrap();
        assert!(
            plan.as_object()
                .unwrap()
                .get("event_count")
                .and_then(JsonValue::as_u64)
                .unwrap_or(0)
                > 0
        );

        let sess = r#"{"preset_slug":"twilight-bells","duration_seconds":30,"completed":true,"notes":"still night"}"#;
        let (status, _, _) =
            http_exchange(addr, "POST", "/api/v1/telemetry/sessions", Some(sess))
                .expect("session");
        assert_eq!(status, 201);

        let (status, _, body) =
            http_exchange(addr, "GET", "/api/v1/telemetry", None).expect("telemetry");
        assert_eq!(status, 200);
        let telem = parse_json(&String::from_utf8_lossy(&body)).unwrap();
        assert_eq!(
            telem
                .as_object()
                .unwrap()
                .get("total_sessions")
                .and_then(JsonValue::as_u64),
            Some(1)
        );
    }
}
