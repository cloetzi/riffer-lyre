use std::{collections::BTreeSet, path::PathBuf};

use matrix_sdk::ruma::{OwnedRoomId, OwnedTransactionId, OwnedUserId};
use serde::{Deserialize, Serialize};
use tokio::sync::mpsc;

#[derive(Clone, Copy, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum Mode {
    Login,
    Serve,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Settings {
    pub mode: Mode,
    pub folder: PathBuf,
    pub homeserver: String,
    pub user: OwnedUserId,
    pub allowed: BTreeSet<OwnedUserId>,
    pub store_key: String,
    pub position: Option<String>,
}

#[derive(Deserialize)]
#[serde(tag = "command", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    Password { password: String },
    Compared { same: bool },
    Send { request: u64, room: OwnedRoomId, text: String, transaction: OwnedTransactionId },
    Typing { room: OwnedRoomId, active: bool },
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Emoji {
    pub symbol: String,
    pub name: String,
}

#[derive(Debug, PartialEq, Serialize)]
#[serde(tag = "event", rename_all = "snake_case")]
pub enum Event {
    PasswordNeeded,
    SignedIn { user: OwnedUserId },
    VerificationNeeded { user: OwnedUserId },
    Compare { user: OwnedUserId, emoji: Vec<Emoji> },
    Verified { user: OwnedUserId },
    VerificationFailed { user: OwnedUserId, problem: String },
    Done,
    Ready,
    Message { room: OwnedRoomId, sender: OwnedUserId, id: String, sent_at_ms: u64, text: String },
    Position { position: String },
    Sent { request: u64 },
    NotSent { request: u64, problem: String },
    Note { text: String },
    Failed { problem: String },
}

pub type Events = mpsc::UnboundedSender<Event>;
pub type Commands = mpsc::UnboundedReceiver<Command>;
