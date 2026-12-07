//! Remote for Cider patch: the receiver → sender direction of the AirPlay 2 event channel, to tell the
//! sender (iPhone) that the volume changed on the receiver's side, so its AirPlay volume slider follows.
//!
//! The message is the one shairport-sync 5.6 sends (`remote/remote.c`, `ap2_event_send_unit_volume_notification`):
//! `POST /command RTSP/1.0` with a binary plist `{type: "sendMediaRemoteCommand", value: "dvlc",
//! volume: <0…1>, params: {volume: <0…1>}}`, encrypted with the event-channel keys (see
//! [`crate::cipher::event_channel`]). The sender answers with an RTSP status line, which is only logged.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;

use log::{debug, warn};
use plist::{Dictionary, Value};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::sync::mpsc::{unbounded_channel, UnboundedSender};

use crate::cipher::event_channel;

/// The event channel of the latest sender, as `(id, outbox)`.
static CHANNEL: Mutex<Option<(u64, UnboundedSender<Vec<u8>>)>> = Mutex::new(None);
/// Bumped each time a sender's event channel comes up (the host pushes its volume then).
static GENERATION: AtomicU64 = AtomicU64::new(0);

/// Increases each time a sender opens its event channel; the host can compare it to notice a new one.
pub fn generation() -> u64 {
    GENERATION.load(Ordering::SeqCst)
}

/// Whether a sender's event channel is open now.
pub fn connected() -> bool {
    CHANNEL.lock().unwrap().is_some()
}

/// Tell the connected sender the receiver's volume (0 = silent, 1 = full; AirPlay dB = 30 · volume − 30).
/// Returns whether there was a sender to tell.
pub fn send_volume(volume: f64) -> bool {
    let volume = volume.clamp(0.0, 1.0);
    let mut params = Dictionary::new();
    params.insert("volume".into(), Value::Real(volume));
    let mut command = Dictionary::new();
    command.insert("type".into(), Value::String("sendMediaRemoteCommand".into()));
    command.insert("value".into(), Value::String("dvlc".into()));
    command.insert("volume".into(), Value::Real(volume));
    command.insert("params".into(), Value::Dictionary(params));
    let mut body = Vec::new();
    if let Err(e) = Value::Dictionary(command).to_writer_binary(&mut body) {
        warn!("volume command plist: {e}");
        return false;
    }
    let mut message = format!(
        "POST /command RTSP/1.0\r\nContent-Length: {}\r\nContent-Type: application/x-apple-binary-plist\r\n\r\n",
        body.len()
    )
    .into_bytes();
    message.extend_from_slice(&body);
    match CHANNEL.lock().unwrap().as_ref() {
        Some((_, outbox)) => outbox.send(message).is_ok(),
        None => false,
    }
}

/// Serve an accepted event channel: send what [`send_volume`] queues, read (and log) the sender's answers.
pub(crate) async fn serve(mut stream: TcpStream, shared_secret: [u8; 64]) {
    let (mut encryptor, mut decryptor) = event_channel(&shared_secret);
    let (outbox, mut queue) = unbounded_channel::<Vec<u8>>();
    let id = GENERATION.fetch_add(1, Ordering::SeqCst) + 1;
    *CHANNEL.lock().unwrap() = Some((id, outbox));
    let mut pending: Vec<u8> = Vec::new();
    let mut buf = [0u8; 4096];
    loop {
        tokio::select! {
            message = queue.recv() => {
                let Some(message) = message else { break };
                if let Err(e) = stream.write_all(&encryptor.encrypt(&message)).await {
                    debug!("event channel: write failed: {e}");
                    break;
                }
            }
            read = stream.read(&mut buf) => {
                match read {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        pending.extend_from_slice(&buf[..n]);
                        match decryptor.decrypt_available(&pending) {
                            Some((plain, used)) => {
                                pending.drain(..used);
                                if !plain.is_empty() {
                                    let text = String::from_utf8_lossy(&plain);
                                    debug!("event channel: {}", text.lines().next().unwrap_or(""));
                                }
                            }
                            None => {
                                debug!("event channel: could not decrypt the sender's answer");
                                pending.clear();
                            }
                        }
                    }
                }
            }
        }
    }
    let mut channel = CHANNEL.lock().unwrap();
    if channel.as_ref().is_some_and(|(current, _)| *current == id) {
        *channel = None;
    }
}
