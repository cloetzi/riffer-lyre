use std::{
    collections::{BTreeMap, BTreeSet},
    time::{Duration, Instant},
};

use anyhow::{Context, Result, bail};
use matrix_sdk::{
    Client, Room, RoomState,
    deserialized_responses::{TimelineEvent, TimelineEventKind},
    ruma::{
        OwnedEventId, OwnedRoomId, OwnedTransactionId, OwnedUserId, RoomId,
        events::room::encrypted::OriginalSyncRoomEncryptedEvent, serde::Raw,
    },
    sync::SyncResponse,
};
use tokio::{task::JoinHandle, time::sleep};

use crate::{
    account,
    media::{self, Downloads, Refused},
    message::{self, Reading},
    protocol::{Command, Commands, Event, Events, Refusal, Settings, Upload},
    room,
    sync::Sync,
    upload::{self, Uploaded},
};

const CONNECT: Duration = Duration::from_secs(20);
const WAIT: Duration = Duration::from_secs(30);
const WAIT_UNSETTLED: Duration = Duration::from_secs(5);
const ROOM_WAIT: Duration = Duration::from_secs(600);
const KEY_WAIT: Duration = Duration::from_secs(120);
const TYPING_AGAIN: Duration = Duration::from_millis(3500);

const UNREADABLE: &str = "I can't read messages of that kind, such as stickers, videos and locations.";
const KEY_MISSING: &str = "I couldn't decrypt a message of yours. Please send it again.";
const TOO_OLD: &str = "I have signed in anew and can't read what you wrote here before that. \
     If something in it is still open, please write it again.";
const UNTRUSTED: &str = "I ignored a message here, because I can't be sure that you wrote it. \
     If it was you, verify the device you wrote it on in its security settings.";

pub async fn run(settings: Settings, commands: Commands, events: Events) -> Result<()> {
    let client = account::open(&settings).await?;
    if !account::restore(&client, &settings).await? {
        bail!("Lyre is not signed in yet; run \"lyre login\" once");
    }
    let downloads = Downloads::open(&settings.folder).await?;
    let mut sync = Sync::new(client.clone(), events.clone(), settings.position.clone());
    let first = tokio::time::timeout(CONNECT, async {
        let unverified =
            account::unverified(&client, &settings.allowed).await.context("the homeserver does not answer")?;
        if !unverified.is_empty() {
            let names: Vec<_> = unverified.iter().map(ToString::to_string).collect();
            bail!("not verified: {}; run \"lyre login\" to compare emoji", names.join(", "));
        }
        sync.next(Duration::ZERO).await
    });
    let first = first.await.context("the homeserver does not answer")??;
    events.send(Event::Ready)?;

    let mut inbox = Inbox::new(client.clone(), settings.allowed.clone(), events.clone());
    let receive = async {
        let mut response = first;
        loop {
            inbox.take(&response).await?;
            if inbox.settled() {
                events.send(Event::Position { position: response.next_batch.clone() })?;
            }
            response = sync.next(if inbox.settled() { WAIT } else { WAIT_UNSETTLED }).await?;
        }
    };
    tokio::select! {
        ended = receive => ended,
        ended = obey(&client, &settings.allowed, &downloads, commands, &events) => ended,
    }
}

async fn obey(
    client: &Client,
    allowed: &BTreeSet<OwnedUserId>,
    downloads: &Downloads,
    mut commands: Commands,
    events: &Events,
) -> Result<()> {
    let mut typing = Typing::default();
    while let Some(command) = commands.recv().await {
        match command {
            Command::Send { request, room, text, transaction } => {
                send(client, allowed, events, request, room, Content::Text(text), transaction);
            }
            Command::SendFile { request, room, file, transaction } => {
                send(client, allowed, events, request, room, Content::File(file), transaction);
            }
            Command::Fetch { request, reference, max_bytes } => {
                let (client, events, file) = (client.clone(), events.clone(), downloads.path(request));
                tokio::spawn(async move {
                    let _ = events.send(match media::fetch(&client, &reference, max_bytes, &file).await {
                        Ok(()) => Event::Fetched { request, file },
                        Err(Refused { reason, problem }) => Event::NotFetched { request, problem, reason },
                    });
                });
            }
            Command::Typing { room, active } => typing.show(client, room, active),
            Command::Password { .. } | Command::NewIdentity { .. } | Command::Compared { .. } => {
                bail!("a command belongs to \"lyre login\"")
            }
        }
    }
    std::future::pending().await
}

fn send(
    client: &Client,
    allowed: &BTreeSet<OwnedUserId>,
    events: &Events,
    request: u64,
    room: OwnedRoomId,
    content: Content,
    transaction: OwnedTransactionId,
) {
    let (client, allowed, events) = (client.clone(), allowed.clone(), events.clone());
    tokio::spawn(async move {
        let _ = events.send(match answer(&client, &allowed, &room, content, transaction).await {
            Ok(Outcome::Sent(id)) => Event::Sent { request, id },
            Ok(Outcome::RoomGone(problem)) => Event::NotSent { request, problem, reason: Refusal::Gone },
            Ok(Outcome::TooLarge(problem)) => Event::NotSent { request, problem, reason: Refusal::TooLarge },
            Err(error) => Event::NotSent { request, problem: format!("{error:#}"), reason: Refusal::Later },
        });
    });
}

pub enum Content {
    Text(String),
    File(Upload),
}

#[derive(Debug, PartialEq)]
pub enum Outcome {
    Sent(OwnedEventId),
    RoomGone(String),
    TooLarge(String),
}

pub async fn answer(
    client: &Client,
    allowed: &BTreeSet<OwnedUserId>,
    room: &RoomId,
    content: Content,
    transaction: OwnedTransactionId,
) -> Result<Outcome> {
    if let Some(problem) = gone(client, allowed, room).await? {
        return Ok(Outcome::RoomGone(problem));
    }
    let content = match content {
        Content::Text(text) => room::text(&text),
        Content::File(file) => {
            let content = match upload::upload(client, file).await? {
                Uploaded::Content(content) => *content,
                Uploaded::TooLarge(problem) => return Ok(Outcome::TooLarge(problem)),
            };
            if let Some(problem) = gone(client, allowed, room).await? {
                return Ok(Outcome::RoomGone(problem));
            }
            content
        }
    };
    let room = client.get_room(room).context("Lyre is not in the room")?;
    Ok(Outcome::Sent(room::send(&room, content, transaction).await?))
}

async fn gone(client: &Client, allowed: &BTreeSet<OwnedUserId>, room: &RoomId) -> Result<Option<String>> {
    let Some(room) = client.get_room(room) else {
        return Ok(Some("Lyre is not in the room".into()));
    };
    match room.state() {
        RoomState::Joined => {}
        RoomState::Invited => bail!("Lyre has not joined the room yet"),
        RoomState::Left | RoomState::Banned | RoomState::Knocked => {
            return Ok(Some("Lyre is not in the room".into()));
        }
    }
    let Some(trouble) = room::trouble(&room, allowed).await? else {
        return Ok(None);
    };
    room::leave(&room, &trouble).await?;
    Ok(Some(format!("Lyre left the room, because {}", trouble.reason())))
}

#[derive(Default)]
struct Typing {
    shown: BTreeMap<OwnedRoomId, JoinHandle<()>>,
}

impl Typing {
    fn show(&mut self, client: &Client, id: OwnedRoomId, active: bool) {
        if let Some(shown) = self.shown.remove(&id) {
            shown.abort();
        }
        let Some(room) = client.get_room(&id) else { return };
        if !active {
            tokio::spawn(async move { room.typing_notice(false).await });
            return;
        }
        let shown = tokio::spawn(async move {
            loop {
                let _ = room.typing_notice(true).await;
                sleep(TYPING_AGAIN).await;
            }
        });
        self.shown.insert(id, shown);
    }
}

struct Late {
    room: Room,
    event: TimelineEvent,
    since: Instant,
}

struct Unchecked {
    events: Vec<TimelineEvent>,
    since: Instant,
    noted: bool,
}

pub struct Inbox {
    client: Client,
    allowed: BTreeSet<OwnedUserId>,
    events: Events,
    late: Vec<Late>,
    unchecked: BTreeMap<OwnedRoomId, Unchecked>,
    told: BTreeSet<OwnedRoomId>,
}

impl Inbox {
    pub fn new(client: Client, allowed: BTreeSet<OwnedUserId>, events: Events) -> Self {
        Self { client, allowed, events, late: Vec::new(), unchecked: BTreeMap::new(), told: BTreeSet::new() }
    }

    pub async fn take(&mut self, response: &SyncResponse) -> Result<()> {
        for text in room::answer_invitations(&self.client, &self.allowed).await {
            self.events.send(Event::Note { text })?;
        }
        for late in std::mem::take(&mut self.late) {
            self.take_late(late).await?;
        }
        for (id, update) in &response.rooms.joined {
            let since = Instant::now();
            let unchecked = self.unchecked.entry(id.clone()).or_insert_with(|| Unchecked {
                events: Vec::new(),
                since,
                noted: false,
            });
            unchecked.events.extend(update.timeline.events.iter().cloned());
        }
        for (id, unchecked) in std::mem::take(&mut self.unchecked) {
            if let Some(room) = self.client.get_room(&id).filter(|room| room.state() == RoomState::Joined) {
                self.take_room(room, unchecked).await?;
            }
        }
        Ok(())
    }

    pub fn settled(&self) -> bool {
        self.late.is_empty() && self.unchecked.is_empty()
    }

    async fn take_room(&mut self, room: Room, mut unchecked: Unchecked) -> Result<()> {
        let text = match room::trouble(&room, &self.allowed).await {
            Ok(None) => {
                for event in &unchecked.events {
                    self.take_event(&room, event, Instant::now()).await?;
                }
                return Ok(());
            }
            Ok(Some(trouble)) => match room::leave(&room, &trouble).await {
                Ok(()) => format!("left a room, because {}", trouble.reason()),
                Err(error) => format!("ignored a room: {error:#}"),
            },
            Err(error) if unchecked.since.elapsed() < ROOM_WAIT => {
                if !unchecked.noted {
                    let text = format!("a room could not be checked, so its messages wait: {error:#}");
                    self.events.send(Event::Note { text })?;
                }
                unchecked.noted = true;
                self.unchecked.insert(room.room_id().to_owned(), unchecked);
                return Ok(());
            }
            Err(error) => format!("ignored messages in a room that could not be checked: {error:#}"),
        };
        self.events.send(Event::Note { text })?;
        Ok(())
    }

    async fn take_late(&mut self, late: Late) -> Result<()> {
        let TimelineEventKind::UnableToDecrypt { event, .. } = &late.event.kind else { return Ok(()) };
        let encrypted: &Raw<OriginalSyncRoomEncryptedEvent> = event.cast_ref_unchecked();
        match late.room.decrypt_event(encrypted, None).await {
            Ok(event) => self.take_event(&late.room, &event, late.since).await,
            Err(_) => self.take_event(&late.room, &late.event, late.since).await,
        }
    }

    async fn take_event(&mut self, room: &Room, event: &TimelineEvent, since: Instant) -> Result<()> {
        if !event.sender().is_some_and(|sender| self.allowed.contains(&sender)) {
            return Ok(());
        }
        match message::read(&self.client, event).await {
            Reading::Nothing | Reading::Verification { .. } => {}
            Reading::Message { sender, id, sent_at_ms, text, reply_to, attachments } => {
                self.told.remove(room.room_id());
                let room = room.room_id().to_owned();
                let id = id.to_string();
                self.events.send(Event::Message { room, sender, id, sent_at_ms, text, reply_to, attachments })?;
            }
            Reading::Unreadable => self.tell(room, event, UNREADABLE),
            Reading::KeyMissing if since.elapsed() < KEY_WAIT => {
                self.late.push(Late { room: room.clone(), event: event.clone(), since });
            }
            Reading::KeyMissing => self.tell_once(room, event, KEY_MISSING)?,
            Reading::TooOld => self.tell_first(room, event, TOO_OLD),
            Reading::Untrusted => self.tell_once(room, event, UNTRUSTED)?,
        }
        Ok(())
    }

    fn tell_once(&mut self, room: &Room, event: &TimelineEvent, text: &'static str) -> Result<()> {
        self.events.send(Event::Note { text: "ignored a message that Lyre could not decrypt or trust".into() })?;
        self.tell_first(room, event, text);
        Ok(())
    }

    fn tell_first(&mut self, room: &Room, event: &TimelineEvent, text: &'static str) {
        if self.told.insert(room.room_id().to_owned()) {
            self.tell(room, event, text);
        }
    }

    fn tell(&self, room: &Room, event: &TimelineEvent, text: &'static str) {
        let Some(id) = event.event_id() else { return };
        let transaction = OwnedTransactionId::from(format!("lyre-notice-{id}"));
        let (room, events) = (room.clone(), self.events.clone());
        tokio::spawn(async move {
            if let Err(error) = room::send(&room, room::text(text), transaction).await {
                let _ = events.send(Event::Note { text: format!("a notice was not sent: {error:#}") });
            }
        });
    }
}
