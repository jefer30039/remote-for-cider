//! Remote for Cider — AirPlay receiver for the bridge (experimental, Linux only).
//!
//! The iPhone app plays silence while it is connected to Cider. When the iPhone's audio output is this
//! receiver, iOS sends its volume buttons and lock-screen slider here, and they become Cider's volume.
//! The audio itself is discarded.
//!
//! The receiver is only announced (offered in the iPhone's AirPlay menu) while Cider is running.
//!
//! It also hangs up the AirPlay connection, which sends the iPhone's audio back to its own speaker:
//! - when the iPhone that is connected no longer has the app connected to the bridge (port 10768) while
//!   Cider plays (after 4 s), or while Cider is paused (after 10 min: iOS suspends the app when nothing
//!   plays, and that also closes its connection, so a paused app looks the same as a closed one);
//! - when Cider has been closed for 10 s;
//! - when the app asks for it (`POST /hang-up` on port 7012, only from the iPhone that is connected).
//!
//! Never kill this receiver while an iPhone is connected to it: iOS then stops sending the volume
//! buttons until the iPhone restarts. Hanging up the connection does not have that problem, so on
//! SIGTERM (systemd stopping it, the computer shutting down) it hangs up first. The installer still
//! checks `--busy` before replacing it.
//!
//! Volume changes are only applied for devices that have used the bridge (their MAC address was seen on
//! port 10768), so anyone else on the network who picks this AirPlay output can't change Cider's volume.

use log::{debug, info, warn};
use openairplay2::{AudioSink, Event, Receiver};
use std::collections::{BTreeSet, HashMap};
use std::io::{Read, Write};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, TcpStream};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

const AIRPLAY_PORT: u16 = 7010;
const CONTROL_PORT: u16 = 7012;
const BRIDGE_PORT: u16 = 10768;
const CIDER: &str = "127.0.0.1:10767";
const APP_NAME: &str = "Remote for Cider (AirPlay)";
const DEFAULT_NAME: &str = "Cider";
const GRACE_PLAYING: Duration = Duration::from_secs(4);
const GRACE_PAUSED: Duration = Duration::from_secs(600);
const GRACE_CIDER_CLOSED: Duration = Duration::from_secs(10);

/// What the threads share.
#[derive(Default)]
struct Shared {
    /// Cider token with the `playback` and `audio` scopes (asked for once; Cider shows a dialog).
    token: Option<String>,
    /// MAC addresses of the devices that have used the bridge.
    known: BTreeSet<String>,
    /// Whether an AirPlay sender is connected.
    connected: bool,
    /// Whether Cider answers.
    cider_up: bool,
    /// Whether Cider is showing the permission dialog right now.
    pairing: bool,
    /// When the last AirPlay audio stream started (iOS sends its stored volume then; see `volume_loop`).
    stream_started: Option<Instant>,
    /// Last volume set on Cider from the iPhone's buttons, and when (so `sync_loop` doesn't send it back).
    last_patched: Option<(f64, Instant)>,
    /// Last volume sent to the iPhone, and when (the iPhone answers with it rounded to its step: ignored).
    last_notified: Option<(f64, Instant)>,
}

type State = Arc<Mutex<Shared>>;

/// Discards the audio but keeps its pace (a blocking write is what paces playback).
struct NullSink {
    rate: u32,
    channels: u16,
}

impl AudioSink for NullSink {
    fn write(&mut self, pcm: &[i16]) {
        let frames = pcm.len() as f64 / self.channels.max(1) as f64;
        std::thread::sleep(Duration::from_secs_f64(frames / self.rate.max(1) as f64));
    }
    fn flush(&mut self) {}
}

// ---------------------------------------------------------------------------------------------------
// Files

fn config_dir() -> PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".config"));
    base.join("remote-for-cider").join("airplay")
}

fn write_private(path: &Path, text: &str) {
    use std::os::unix::fs::OpenOptionsExt;
    let tmp = path.with_extension("tmp");
    let ok = std::fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp)
        .and_then(|mut f| f.write_all(text.as_bytes()))
        .and_then(|_| std::fs::rename(&tmp, path));
    if let Err(e) = ok {
        warn!("Could not save {}: {e}", path.display());
    }
}

/// A locally administered MAC address of our own, made once: iOS identifies AirPlay receivers by it,
/// and two receivers with the same one get merged into a single output.
fn load_or_create_mac(dir: &Path) -> [u8; 6] {
    let path = dir.join("device-id");
    if let Ok(text) = std::fs::read_to_string(&path) {
        let bytes: Vec<u8> = text.trim().split(':').filter_map(|h| u8::from_str_radix(h, 16).ok()).collect();
        if let Ok(mac) = <[u8; 6]>::try_from(bytes) {
            return mac;
        }
    }
    let mut mac = [0u8; 6];
    if std::fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut mac)).is_err() {
        let n = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_nanos();
        mac.copy_from_slice(&n.to_le_bytes()[..6]);
    }
    mac[0] = (mac[0] & 0xfe) | 0x02;
    write_private(&path, &format_mac(&mac));
    mac
}

fn format_mac(mac: &[u8]) -> String {
    mac.iter().map(|b| format!("{b:02x}")).collect::<Vec<_>>().join(":")
}

fn save_known(dir: &Path, known: &BTreeSet<String>) {
    write_private(&dir.join("known-devices"), &(known.iter().cloned().collect::<Vec<_>>().join("\n") + "\n"));
}

// ---------------------------------------------------------------------------------------------------
// Cider's API (plain HTTP/1.0 on 127.0.0.1:10767)

fn http(method: &str, path: &str, token: Option<&str>, body: Option<&str>, timeout: Duration) -> std::io::Result<(u16, String)> {
    let addr: SocketAddr = CIDER.parse().expect("address");
    let mut s = TcpStream::connect_timeout(&addr, Duration::from_secs(2))?;
    s.set_read_timeout(Some(timeout))?;
    s.set_write_timeout(Some(Duration::from_secs(2)))?;
    let mut req = format!("{method} {path} HTTP/1.0\r\nHost: 127.0.0.1\r\n");
    if let Some(t) = token {
        req.push_str(&format!("apptoken: {t}\r\n"));
    }
    match body {
        Some(b) => req.push_str(&format!("Content-Type: application/json\r\nContent-Length: {}\r\n\r\n{b}", b.len())),
        None => req.push_str("\r\n"),
    }
    s.write_all(req.as_bytes())?;
    let mut out = Vec::new();
    s.read_to_end(&mut out)?;
    let text = String::from_utf8_lossy(&out).into_owned();
    let status = text.split_whitespace().nth(1).and_then(|c| c.parse().ok()).unwrap_or(0);
    let body = text.split_once("\r\n\r\n").map(|(_, b)| b.to_string()).unwrap_or_default();
    Ok((status, body))
}

/// The string value of `"key":"…"` in a JSON text (enough for Cider's compact answers).
fn json_str(text: &str, key: &str) -> Option<String> {
    let start = text.find(&format!("\"{key}\":\""))? + key.len() + 4;
    let rest = &text[start..];
    let end = rest.find('"')?;
    Some(rest[..end].to_string())
}

fn token_rejected(status: u16, body: &str) -> bool {
    (status == 401 || status == 403) && body.contains("UNAUTHORIZED_APP_TOKEN")
}

fn forget_token(state: &State, dir: &Path) {
    let mut s = state.lock().unwrap();
    if s.token.take().is_some() {
        warn!("Cider no longer accepts our token (was the permission removed?); asking again.");
        let _ = std::fs::remove_file(dir.join("token"));
    }
}

/// Whether Cider is running: any HTTP answer counts (without a token it answers 403).
fn cider_up() -> bool {
    matches!(http("GET", "/api/v2/client/info", None, None, Duration::from_secs(3)), Ok((status, _)) if status > 0)
}

/// `Some(true)` playing, `Some(false)` not playing, `None` unknown.
fn cider_playing(state: &State, dir: &Path) -> Option<bool> {
    let token = state.lock().unwrap().token.clone()?;
    match http("GET", "/api/v2/playback", Some(&token), None, Duration::from_secs(3)) {
        Ok((200, body)) => Some(json_str(&body, "state").as_deref() == Some("playing")),
        Ok((status, body)) if token_rejected(status, &body) => {
            forget_token(state, dir);
            None
        }
        _ => None,
    }
}

/// `POST /api/v2/auth/request`, which only answers once someone approves Cider's dialog (up to 2 minutes).
/// Cider closes connections that stay silent for 30 s, so an empty line (allowed before a request line) is
/// sent every 10 s while waiting.
fn request_token() -> std::io::Result<(u16, String)> {
    let addr: SocketAddr = CIDER.parse().expect("address");
    let mut s = TcpStream::connect_timeout(&addr, Duration::from_secs(2))?;
    s.set_write_timeout(Some(Duration::from_secs(2)))?;
    s.set_read_timeout(Some(Duration::from_secs(10)))?;
    let body = format!(r#"{{"app_name":"{APP_NAME}","scopes":["playback","audio"]}}"#);
    let req = format!(
        "POST /api/v2/auth/request HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    );
    s.write_all(req.as_bytes())?;
    let start = Instant::now();
    let mut out = Vec::new();
    let mut buf = [0u8; 4096];
    while start.elapsed() < Duration::from_secs(150) {
        match s.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => out.extend_from_slice(&buf[..n]),
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {
                if !out.is_empty() {
                    break;
                }
                s.write_all(b"\r\n")?;
            }
            Err(e) => return Err(e),
        }
    }
    let text = String::from_utf8_lossy(&out).into_owned();
    let status = text.split_whitespace().nth(1).and_then(|c| c.parse().ok()).unwrap_or(0);
    let body = text.split_once("\r\n\r\n").map(|(_, b)| b.to_string()).unwrap_or_default();
    Ok((status, body))
}

/// Asks Cider for a token once it is running. Cider shows a dialog that someone must approve on the computer.
fn pairing_loop(state: State, dir: PathBuf) {
    let mut next_try = Instant::now();
    loop {
        std::thread::sleep(Duration::from_secs(2));
        let (has_token, up) = {
            let s = state.lock().unwrap();
            (s.token.is_some(), s.cider_up)
        };
        if has_token || !up || Instant::now() < next_try {
            continue;
        }
        info!("Asking Cider for permission: approve \"{APP_NAME}\" in Cider's dialog.");
        state.lock().unwrap().pairing = true;
        let answer = request_token();
        state.lock().unwrap().pairing = false;
        let wait = match answer {
            Ok((200, b)) => match json_str(&b, "token") {
                Some(t) => {
                    write_private(&dir.join("token"), &t);
                    state.lock().unwrap().token = Some(t);
                    info!("Cider approved it.");
                    Duration::ZERO
                }
                None => Duration::from_secs(60),
            },
            // Also when an earlier dialog is still on screen (Cider logs it as denied, reason "busy").
            // Each denial counts toward Cider's 15-minute ban (3 in 5 minutes), so wait well past that.
            Ok((403, _)) => {
                warn!("Cider declined (or an earlier dialog is still open); asking again in 15 minutes (or restart the service).");
                Duration::from_secs(900)
            }
            Ok((408, _)) => {
                warn!("Nobody answered Cider's dialog in 2 minutes; asking again in 10 minutes.");
                Duration::from_secs(600)
            }
            Ok((409, _)) => Duration::from_secs(30),
            Ok((429, _)) => Duration::from_secs(300),
            Ok((status, _)) => {
                warn!("Cider answered {status} to the permission request; trying again in a minute.");
                Duration::from_secs(60)
            }
            Err(e) => {
                warn!("Permission request failed: {e}");
                Duration::from_secs(60)
            }
        };
        next_try = Instant::now() + wait;
    }
}

// ---------------------------------------------------------------------------------------------------
// Network state (Linux: /proc/net/tcp* and the neighbour table)

/// Remote addresses of the established TCP connections to a local port.
fn established(port: u16) -> Vec<IpAddr> {
    connections(port).into_iter().map(|(ip, _)| ip).collect()
}

/// Remote address and port of the established TCP connections to a local port.
fn connections(port: u16) -> Vec<(IpAddr, u16)> {
    let mut out = Vec::new();
    for file in ["/proc/net/tcp", "/proc/net/tcp6"] {
        let Ok(text) = std::fs::read_to_string(file) else { continue };
        for line in text.lines().skip(1) {
            let f: Vec<&str> = line.split_whitespace().collect();
            if f.len() < 4 || f[3] != "01" {
                continue;
            }
            let (Some((_, local_port)), Some(remote)) = (parse_proc_addr(f[1]), parse_proc_addr(f[2])) else {
                continue;
            };
            if local_port == port {
                out.push(remote);
            }
        }
    }
    out
}

/// `0100007F:1F90` → 127.0.0.1:8080 (each 32-bit word is in host byte order).
fn parse_proc_addr(text: &str) -> Option<(IpAddr, u16)> {
    let (ip, port) = text.split_once(':')?;
    let port = u16::from_str_radix(port, 16).ok()?;
    let mut bytes = Vec::new();
    for word in (0..ip.len()).step_by(8) {
        let w = u32::from_str_radix(ip.get(word..word + 8)?, 16).ok()?;
        bytes.extend_from_slice(&w.to_ne_bytes());
    }
    let ip = match bytes.len() {
        4 => IpAddr::V4(Ipv4Addr::new(bytes[0], bytes[1], bytes[2], bytes[3])),
        16 => IpAddr::V6(Ipv6Addr::from(<[u8; 16]>::try_from(bytes).ok()?)),
        _ => return None,
    };
    Some((canonical(ip), port))
}

fn canonical(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(v6) => v6.to_ipv4_mapped().map(IpAddr::V4).unwrap_or(IpAddr::V6(v6)),
        v4 => v4,
    }
}

/// IP → MAC from the neighbour table (IPv4 ARP and IPv6 neighbour discovery).
fn neighbors() -> HashMap<IpAddr, String> {
    let mut map = HashMap::new();
    let Ok(out) = Command::new("ip").args(["neigh", "show"]).output() else { return map };
    for line in String::from_utf8_lossy(&out.stdout).lines() {
        let f: Vec<&str> = line.split_whitespace().collect();
        let Some(i) = f.iter().position(|w| *w == "lladdr") else { continue };
        let (Some(ip), Some(mac)) = (f.first().and_then(|a| a.parse::<IpAddr>().ok()), f.get(i + 1)) else { continue };
        map.insert(canonical(ip), mac.to_lowercase());
    }
    map
}

/// Tailscale addresses (100.64.0.0/10): they can't be matched to a MAC address.
fn is_tailscale(ip: &IpAddr) -> bool {
    matches!(ip, IpAddr::V4(v4) if v4.octets()[0] == 100 && (v4.octets()[1] & 0xc0) == 64)
}

fn is_loopback(ip: &IpAddr) -> bool {
    canonical(*ip).is_loopback()
}

/// MACs of the AirPlay senders connected now.
fn sender_macs(neigh: &HashMap<IpAddr, String>) -> BTreeSet<String> {
    established(AIRPLAY_PORT).iter().filter_map(|ip| neigh.get(ip).cloned()).collect()
}

// ---------------------------------------------------------------------------------------------------
// Watcher

fn hang_up(why: &str) -> bool {
    let done = openairplay2::hang_up();
    if done {
        info!("Hung up the AirPlay connection: {why}.");
    }
    done
}

fn watch_loop(state: State, dir: PathBuf) {
    let mut away_since: Option<Instant> = None;
    let mut cider_down_since: Option<Instant> = None;
    let mut was_up = false;
    loop {
        std::thread::sleep(Duration::from_secs(1));
        let up = cider_up();
        if up && !was_up {
            // Check the saved token as soon as Cider opens: Cider 4.1 drops every app token when it imports the
            // 4.0 settings, and otherwise we would only notice (and show Cider's dialog) once an iPhone connects
            // and its volume keys silently do nothing.
            state.lock().unwrap().cider_up = true;
            let _ = cider_playing(&state, &dir);
        }
        was_up = up;
        let neigh = neighbors();
        let clients = established(BRIDGE_PORT);
        let senders = established(AIRPLAY_PORT);
        {
            let mut s = state.lock().unwrap();
            s.cider_up = up;
            s.connected = !senders.is_empty();
            let mut changed = false;
            for c in &clients {
                if let Some(mac) = neigh.get(c) {
                    if s.known.insert(mac.clone()) {
                        info!("Device {mac} uses the bridge: its AirPlay volume will reach Cider.");
                        changed = true;
                    }
                }
            }
            if changed {
                save_known(&dir, &s.known);
            }
        }
        if senders.is_empty() {
            away_since = None;
            cider_down_since = None;
            continue;
        }
        let now = Instant::now();
        if !up {
            away_since = None;
            if now.duration_since(*cider_down_since.get_or_insert(now)) >= GRACE_CIDER_CLOSED {
                hang_up("Cider is closed");
                cider_down_since = None;
                std::thread::sleep(Duration::from_secs(5));
            }
            continue;
        }
        cider_down_since = None;
        let macs: BTreeSet<String> = senders.iter().filter_map(|ip| neigh.get(ip).cloned()).collect();
        let present = clients
            .iter()
            .any(|c| is_tailscale(c) || neigh.get(c).is_some_and(|m| macs.contains(m)));
        if present || macs.is_empty() {
            away_since = None;
            continue;
        }
        let paused = cider_playing(&state, &dir) == Some(false);
        let grace = if paused { GRACE_PAUSED } else { GRACE_PLAYING };
        let since = *away_since.get_or_insert_with(|| {
            debug!("The connected iPhone left the bridge (Cider {}).", if paused { "paused" } else { "playing" });
            now
        });
        if now.duration_since(since) >= grace {
            hang_up("the app is no longer connected to the bridge");
            away_since = None;
            std::thread::sleep(Duration::from_secs(5));
        }
    }
}

// ---------------------------------------------------------------------------------------------------
// Volume

/// AirPlay dB (0 = full, about −30 = minimum, −144 = mute) → Cider's 0…1.
fn to_cider(db: f32) -> f64 {
    if db <= -30.0 {
        0.0
    } else {
        ((db as f64 + 30.0) / 30.0).clamp(0.0, 1.0)
    }
}

/// How long after a sender connects (or starts a stream) its volume is ignored.
const SETTLE: Duration = Duration::from_secs(2);

fn volume_loop(state: State, dir: PathBuf, rx: mpsc::Receiver<f32>) {
    let mut last_ignored = Instant::now() - Duration::from_secs(60);
    // When each AirPlay connection was first seen.
    let mut first_seen: HashMap<(IpAddr, u16), Instant> = HashMap::new();
    while let Ok(mut db) = rx.recv() {
        // Only the latest value matters: holding a button sends many.
        while let Ok(next) = rx.try_recv() {
            db = next;
        }
        // On connecting (and again when a stream starts) iOS sends the volume it stored for this receiver,
        // not a button press: applying it made Cider jump to that volume (the user preferred it ignored).
        let now = Instant::now();
        let current = connections(AIRPLAY_PORT);
        first_seen.retain(|c, _| current.contains(c));
        for c in &current {
            first_seen.entry(*c).or_insert(now);
        }
        let newest = first_seen.values().max().copied();
        let stream = state.lock().unwrap().stream_started;
        if newest.is_none_or(|t| t.elapsed() < SETTLE) || stream.is_some_and(|t| t.elapsed() < SETTLE) {
            debug!("Ignored the volume iOS sends when it connects ({db:.2} dB).");
            continue;
        }
        let macs = sender_macs(&neighbors());
        let (token, allowed) = {
            let s = state.lock().unwrap();
            (s.token.clone(), macs.iter().any(|m| s.known.contains(m)))
        };
        if !allowed {
            if last_ignored.elapsed() > Duration::from_secs(30) {
                info!("Volume ignored: the AirPlay sender ({}) has not used the bridge.", macs.iter().cloned().collect::<Vec<_>>().join(", "));
                last_ignored = Instant::now();
            }
            continue;
        }
        let Some(token) = token else {
            info!("Volume ignored: Cider has not approved \"{APP_NAME}\" yet.");
            continue;
        };
        let v = to_cider(db);
        // The iPhone answering a volume we just sent it (`sync_loop`), rounded to its 1/16 step.
        let echo = state.lock().unwrap().last_notified.is_some_and(|(n, t)| t.elapsed() < SETTLE && (n - v).abs() <= 0.07);
        if echo {
            debug!("Ignored the iPhone's echo of Cider's volume ({db:.2} dB).");
            continue;
        }
        let body = format!("{{\"volume\":{v:.3}}}");
        match http("PATCH", "/api/v2/audio/volume", Some(&token), Some(&body), Duration::from_secs(3)) {
            Ok((200, _)) => {
                state.lock().unwrap().last_patched = Some((v, Instant::now()));
                info!("Volume {db:.2} dB → Cider {v:.3}");
            }
            Ok((status, body)) if token_rejected(status, &body) => forget_token(&state, &dir),
            Ok((status, _)) => warn!("Cider answered {status} to a volume change."),
            Err(e) => warn!("Volume change failed: {e}"),
        }
    }
}

// ---------------------------------------------------------------------------------------------------
// Cider → iPhone volume

/// Cider's volume (0…1).
fn cider_volume(state: &State, dir: &Path) -> Option<f64> {
    let token = state.lock().unwrap().token.clone()?;
    match http("GET", "/api/v2/audio/volume", Some(&token), None, Duration::from_secs(3)) {
        Ok((200, body)) => {
            let start = body.find("\"volume\":")? + 9;
            let rest = &body[start..];
            let end = rest.find(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-' || c == 'e' || c == 'E')).unwrap_or(rest.len());
            rest[..end].parse().ok()
        }
        Ok((status, body)) if token_rejected(status, &body) => {
            forget_token(state, dir);
            None
        }
        _ => None,
    }
}

/// Keeps the iPhone's AirPlay volume slider on Cider's volume: when an iPhone opens its event channel it gets
/// Cider's volume, and then every change made on Cider (in Cider, from the app, from another device) is sent
/// to it. Changes that came from the iPhone's own buttons are not sent back.
fn sync_loop(state: State, dir: PathBuf) {
    let mut seen_generation = openairplay2::remote::generation();
    let mut last: Option<f64> = None;
    loop {
        std::thread::sleep(Duration::from_millis(500));
        if !openairplay2::remote::connected() {
            last = None;
            continue;
        }
        let Some(v) = cider_volume(&state, &dir) else { continue };
        let generation = openairplay2::remote::generation();
        let fresh = generation != seen_generation;
        let changed = last.is_none_or(|l| (l - v).abs() > 0.004);
        last = Some(v);
        if !fresh && !changed {
            continue;
        }
        seen_generation = generation;
        if !fresh {
            let ours = state.lock().unwrap().last_patched.is_some_and(|(p, t)| t.elapsed() < Duration::from_secs(3) && (p - v).abs() <= 0.004);
            if ours {
                continue;
            }
        }
        if openairplay2::remote::send_volume(v) {
            state.lock().unwrap().last_notified = Some((v, Instant::now()));
            info!("Cider volume {v:.3} → iPhone{}", if fresh { " (on connecting)" } else { "" });
        }
    }
}

// ---------------------------------------------------------------------------------------------------
// Stopping

/// When systemd stops the receiver (the computer shuts down or restarts, or the service is stopped), the
/// iPhone is hung up first, so it goes back to its speaker cleanly instead of seeing the receiver vanish:
/// a receiver that disappears with an iPhone connected leaves its volume buttons dead until it restarts.
async fn stop_gracefully() {
    use tokio::signal::unix::{signal, SignalKind};
    let (Ok(mut term), Ok(mut int)) = (signal(SignalKind::terminate()), signal(SignalKind::interrupt())) else {
        warn!("Could not watch for the stop signal.");
        return;
    };
    tokio::select! {
        _ = term.recv() => {}
        _ = int.recv() => {}
    }
    if !established(AIRPLAY_PORT).is_empty() && hang_up("the receiver is stopping") {
        // Time for the connection to close before the process goes away.
        tokio::time::sleep(Duration::from_millis(1500)).await;
    }
    info!("Stopped.");
    std::process::exit(0);
}

// ---------------------------------------------------------------------------------------------------
// Announcement

/// Announces the receiver over mDNS (Avahi) while Cider is running and withdraws it once Cider has been
/// closed for 10 s. Withdrawing it doesn't touch the connections (the watcher hangs those up), so an
/// iPhone that is connected keeps its volume buttons working.
async fn advertise_loop(state: State, name: String, records: Vec<String>) {
    let mut advertisement: Option<openairplay2::avahi::Advertisement> = None;
    let mut down_since: Option<Instant> = None;
    let mut next_try = Instant::now();
    loop {
        tokio::time::sleep(Duration::from_secs(1)).await;
        let up = state.lock().unwrap().cider_up;
        if up {
            down_since = None;
            if advertisement.is_none() && Instant::now() >= next_try {
                match openairplay2::avahi::publish(&name, "_airplay._tcp", AIRPLAY_PORT, &records).await {
                    Ok(a) => {
                        info!("Cider is running: announcing the AirPlay receiver \"{name}\".");
                        advertisement = Some(a);
                    }
                    Err(e) => {
                        warn!("Could not announce the receiver ({e}); is avahi-daemon running? Trying again in 10 s.");
                        next_try = Instant::now() + Duration::from_secs(10);
                    }
                }
            }
        } else if advertisement.is_some() {
            let since = *down_since.get_or_insert_with(Instant::now);
            if since.elapsed() >= GRACE_CIDER_CLOSED {
                advertisement = None;
                down_since = None;
                info!("Cider is closed: the AirPlay receiver is no longer announced.");
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------------
// Control port (7012): GET /status, POST /hang-up

async fn control_server(state: State, name: String) {
    let listener = match tokio::net::TcpListener::bind(SocketAddr::from((Ipv6Addr::UNSPECIFIED, CONTROL_PORT))).await {
        Ok(l) => l,
        Err(_) => match tokio::net::TcpListener::bind(SocketAddr::from((Ipv4Addr::UNSPECIFIED, CONTROL_PORT))).await {
            Ok(l) => l,
            Err(e) => {
                warn!("Control port {CONTROL_PORT} unavailable: {e}");
                return;
            }
        },
    };
    loop {
        let Ok((mut stream, peer)) = listener.accept().await else { continue };
        let state = state.clone();
        let name = name.clone();
        tokio::spawn(async move {
            let mut buf = vec![0u8; 2048];
            let n = match tokio::time::timeout(Duration::from_secs(2), stream.read(&mut buf)).await {
                Ok(Ok(n)) => n,
                _ => return,
            };
            let request = String::from_utf8_lossy(&buf[..n]).into_owned();
            let mut first = request.lines().next().unwrap_or("").split_whitespace();
            let method = first.next().unwrap_or("").to_string();
            let path = first.next().unwrap_or("").to_string();
            let (status, body) = tokio::task::spawn_blocking(move || answer(&state, &name, method, path, canonical(peer.ip())))
                .await
                .unwrap_or((500, "{}".into()));
            let reason = match status {
                200 => "OK",
                403 => "Forbidden",
                404 => "Not Found",
                _ => "Error",
            };
            let response = format!(
                "HTTP/1.0 {status} {reason}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                body.len()
            );
            let _ = stream.write_all(response.as_bytes()).await;
        });
    }
}

fn answer(state: &State, name: &str, method: String, path: String, peer: IpAddr) -> (u16, String) {
    match (method.as_str(), path.as_str()) {
        ("GET", "/status") => {
            let s = state.lock().unwrap();
            let body = format!(
                r#"{{"name":"{}","version":"{}","connected":{},"paired":{},"pairing":{},"cider":{}}}"#,
                name.replace('"', "'"),
                env!("CARGO_PKG_VERSION"),
                s.connected,
                s.token.is_some(),
                s.pairing,
                s.cider_up
            );
            (200, body)
        }
        ("POST", "/hang-up") => {
            let neigh = neighbors();
            let allowed = is_loopback(&peer) || neigh.get(&peer).is_some_and(|m| sender_macs(&neigh).contains(m));
            if !allowed {
                return (403, r#"{"error":"only the connected device can hang up"}"#.into());
            }
            let done = hang_up("the app asked for it");
            (200, format!(r#"{{"ok":true,"hungUp":{done}}}"#))
        }
        _ => (404, r#"{"error":"not found"}"#.into()),
    }
}

// ---------------------------------------------------------------------------------------------------

/// `--busy`: exit 0 if an iPhone is connected to the running receiver, 1 if not, 2 if it isn't running.
fn busy() -> i32 {
    let addr = SocketAddr::from((Ipv4Addr::LOCALHOST, CONTROL_PORT));
    let Ok(mut s) = TcpStream::connect_timeout(&addr, Duration::from_secs(2)) else { return 2 };
    let _ = s.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = s.write_all(b"GET /status HTTP/1.0\r\n\r\n");
    let mut out = String::new();
    let _ = s.read_to_string(&mut out);
    if out.contains("\"connected\":true") {
        0
    } else {
        1
    }
}

/// `--status`: print the running receiver's status.
fn status() -> i32 {
    let addr = SocketAddr::from((Ipv4Addr::LOCALHOST, CONTROL_PORT));
    let Ok(mut s) = TcpStream::connect_timeout(&addr, Duration::from_secs(2)) else {
        println!("not running");
        return 2;
    };
    let _ = s.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = s.write_all(b"GET /status HTTP/1.0\r\n\r\n");
    let mut out = String::new();
    let _ = s.read_to_string(&mut out);
    println!("{}", out.split_once("\r\n\r\n").map(|(_, b)| b).unwrap_or(""));
    0
}

#[tokio::main]
async fn main() -> std::io::Result<()> {
    let mut name = DEFAULT_NAME.to_string();
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--busy" => std::process::exit(busy()),
            "--status" => std::process::exit(status()),
            "--version" => {
                println!("{}", env!("CARGO_PKG_VERSION"));
                return Ok(());
            }
            "--name" => name = args.next().unwrap_or(name),
            _ => {
                eprintln!("Usage: remote-for-cider-airplay [--name NAME] | --status | --busy | --version");
                std::process::exit(64);
            }
        }
    }
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info")).init();

    let dir = config_dir();
    std::fs::create_dir_all(&dir)?;
    let mac = load_or_create_mac(&dir);
    let token = std::fs::read_to_string(dir.join("token")).ok().map(|t| t.trim().to_string()).filter(|t| !t.is_empty());
    let known: BTreeSet<String> = std::fs::read_to_string(dir.join("known-devices"))
        .unwrap_or_default()
        .lines()
        .map(|l| l.trim().to_lowercase())
        .filter(|l| !l.is_empty())
        .collect();
    let state: State = Arc::new(Mutex::new(Shared { token, known, ..Default::default() }));

    // The receiver is only announced while Cider is running (`advertise_loop`), so the iPhone doesn't
    // offer an output that would hang up 10 s later.
    let receiver = Receiver::builder()
        .name(name.clone())
        .port(AIRPLAY_PORT)
        .mac(mac)
        .identity_path(dir.join("identity"))
        .advertise(false)
        .build()?;
    let records = receiver.txt_records();
    info!("AirPlay receiver \"{name}\" on port {AIRPLAY_PORT} (control on {CONTROL_PORT}, device id {}).", format_mac(&mac));

    let (volume_tx, volume_rx) = mpsc::channel::<f32>();
    {
        let (state, dir) = (state.clone(), dir.clone());
        std::thread::spawn(move || watch_loop(state, dir));
    }
    {
        let (state, dir) = (state.clone(), dir.clone());
        std::thread::spawn(move || pairing_loop(state, dir));
    }
    {
        let (state, dir) = (state.clone(), dir.clone());
        std::thread::spawn(move || volume_loop(state, dir, volume_rx));
    }
    {
        let (state, dir) = (state.clone(), dir.clone());
        std::thread::spawn(move || sync_loop(state, dir));
    }
    tokio::spawn(stop_gracefully());
    tokio::spawn(advertise_loop(state.clone(), name.clone(), records));
    tokio::spawn(control_server(state.clone(), name));

    let (events, mut rx) = tokio::sync::mpsc::unbounded_channel();
    tokio::spawn(async move {
        while let Some(event) = rx.recv().await {
            match event {
                Event::Volume { db } => {
                    debug!("AirPlay volume {db:.2} dB");
                    let _ = volume_tx.send(db);
                }
                Event::SessionStarted { peer, .. } => {
                    state.lock().unwrap().stream_started = Some(Instant::now());
                    info!("AirPlay audio from {}", canonical(peer));
                }
                Event::SessionEnded => debug!("AirPlay audio stopped"),
                other => debug!("{other:?}"),
            }
        }
    });
    receiver
        .run(|rate, channels| Box::new(NullSink { rate, channels: channels.into() }), events)
        .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn proc_addresses() {
        assert_eq!(parse_proc_addr("0100007F:1F90"), Some(("127.0.0.1".parse().unwrap(), 8080)));
        // ::ffff:192.168.1.15 → the IPv4 address
        assert_eq!(
            parse_proc_addr("0000000000000000FFFF00000F01A8C0:2A00"),
            Some(("192.168.1.15".parse().unwrap(), 10752))
        );
        // fe80::18d6:ff9e:177:fa6
        assert_eq!(
            parse_proc_addr("000080FE000000009EFFD618A60F7701:1B62"),
            Some(("fe80::18d6:ff9e:177:fa6".parse::<IpAddr>().unwrap(), 7010))
        );
    }

    #[test]
    fn json_values() {
        let body = r#"{"status":"ok","data":{"token":"abc123","scopes":["audio"]}}"#;
        assert_eq!(json_str(body, "token").as_deref(), Some("abc123"));
        assert_eq!(json_str(r#"{"data":{"state":"paused"}}"#, "state").as_deref(), Some("paused"));
        assert_eq!(json_str("{}", "token"), None);
    }

    #[test]
    fn volume_scale() {
        assert_eq!(to_cider(0.0), 1.0);
        assert_eq!(to_cider(-144.0), 0.0);
        assert!((to_cider(-15.0) - 0.5).abs() < 1e-9);
    }

    #[test]
    fn tailscale_range() {
        assert!(is_tailscale(&"100.64.242.48".parse().unwrap()));
        assert!(!is_tailscale(&"100.128.0.1".parse().unwrap()));
        assert!(!is_tailscale(&"192.168.1.9".parse().unwrap()));
    }
}
