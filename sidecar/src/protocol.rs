use std::{collections::BTreeSet, path::PathBuf};

use matrix_sdk::ruma::{OwnedEventId, OwnedRoomId, OwnedTransactionId, OwnedUserId};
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
#[serde(deny_unknown_fields)]
pub struct Upload {
    pub path: PathBuf,
    pub filename: String,
    pub caption: Option<String>,
}

#[derive(Deserialize)]
#[serde(tag = "command", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    Password { password: String },
    NewIdentity { wanted: bool },
    Compared { same: bool },
    Send { request: u64, room: OwnedRoomId, text: String, transaction: OwnedTransactionId },
    SendFile { request: u64, room: OwnedRoomId, file: Upload, transaction: OwnedTransactionId },
    Typing { room: OwnedRoomId, active: bool },
    Fetch { request: u64, reference: String, max_bytes: usize },
}

#[derive(Debug, PartialEq, Serialize)]
#[cfg_attr(test, derive(Deserialize))]
pub struct Emoji {
    pub symbol: String,
    pub name: String,
}

#[derive(Debug, PartialEq, Serialize)]
#[cfg_attr(test, derive(Deserialize))]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Photo,
    Voice,
    File,
}

#[derive(Debug, PartialEq, Serialize)]
#[cfg_attr(test, derive(Deserialize))]
pub struct Attachment {
    pub kind: Kind,
    pub media_type: String,
    pub size: u64,
    pub filename: Option<String>,
    pub reference: String,
}

#[derive(Debug, PartialEq, Serialize)]
#[cfg_attr(test, derive(Deserialize))]
#[serde(rename_all = "snake_case")]
pub enum Refusal {
    Later,
    Gone,
    TooLarge,
}

#[derive(Debug, PartialEq, Serialize)]
#[cfg_attr(test, derive(Deserialize))]
#[serde(tag = "event", rename_all = "snake_case")]
pub enum Event {
    PasswordNeeded,
    IdentityLost {
        user: OwnedUserId,
    },
    SignedIn {
        user: OwnedUserId,
    },
    VerificationNeeded {
        user: OwnedUserId,
    },
    Compare {
        user: OwnedUserId,
        emoji: Vec<Emoji>,
    },
    Verified {
        user: OwnedUserId,
    },
    VerificationFailed {
        user: OwnedUserId,
        problem: String,
    },
    Done,
    Ready,
    Message {
        room: OwnedRoomId,
        sender: OwnedUserId,
        id: String,
        sent_at_ms: u64,
        text: String,
        reply_to: Option<OwnedEventId>,
        attachments: Vec<Attachment>,
    },
    Position {
        position: String,
    },
    Sent {
        request: u64,
        id: OwnedEventId,
    },
    NotSent {
        request: u64,
        problem: String,
        reason: Refusal,
    },
    Fetched {
        request: u64,
        file: PathBuf,
    },
    NotFetched {
        request: u64,
        problem: String,
        reason: Refusal,
    },
    Note {
        text: String,
    },
    Failed {
        problem: String,
    },
}

pub type Events = mpsc::UnboundedSender<Event>;
pub type Commands = mpsc::UnboundedReceiver<Command>;

#[cfg(test)]
mod tests {
    use serde::de::DeserializeOwned;
    use serde_json::{Value, from_str, json, to_value};

    use super::*;

    const COMMANDS: &str = include_str!("../../test/fixtures/matrix_protocol/commands.jsonl");
    const EVENTS: &str = include_str!("../../test/fixtures/matrix_protocol/events.jsonl");

    fn written_kinds(lines: &str, tag: &str) -> BTreeSet<String> {
        let values = lines.lines().map(|line| from_str::<Value>(line).unwrap());
        values.filter_map(|value| Some(value.get(tag)?.as_str()?.to_owned())).collect()
    }

    fn known_kinds<T: DeserializeOwned>(tag: &str) -> BTreeSet<String> {
        let refused = serde_json::from_value::<T>(json!({ tag: "" })).err().unwrap().to_string();
        refused.split('`').skip(3).step_by(2).map(ToOwned::to_owned).collect()
    }

    fn assert_reads<T: DeserializeOwned>(line: &str) {
        if let Err(error) = from_str::<T>(line) {
            panic!("{line}: {error}");
        }
    }

    #[test]
    fn reads_the_settings_and_every_command_that_ruby_writes() {
        let (commands, settings): (Vec<_>, Vec<_>) = COMMANDS.lines().partition(|line| line.contains("\"command\""));
        settings.into_iter().for_each(assert_reads::<Settings>);
        commands.into_iter().for_each(assert_reads::<Command>);
        assert_eq!(written_kinds(COMMANDS, "command"), known_kinds::<Command>("command"));
        assert_eq!(written_kinds(COMMANDS, "mode"), ["login", "serve"].map(String::from).into());
    }

    #[test]
    fn writes_every_event_that_ruby_reads() {
        for line in EVENTS.lines() {
            let event: Event = from_str(line).unwrap_or_else(|error| panic!("{line}: {error}"));
            assert_eq!(to_value(event).unwrap(), from_str::<Value>(line).unwrap());
        }
        assert_eq!(written_kinds(EVENTS, "event"), known_kinds::<Event>("event"));
    }
}
