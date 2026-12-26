use std::{collections::BTreeSet, time::Duration};

use anyhow::{Context, Result, bail};
use futures_util::StreamExt;
use matrix_sdk::{
    Client,
    encryption::verification::{
        SasState, SasVerification, Verification, VerificationRequest, VerificationRequestState,
    },
    ruma::OwnedUserId,
    sync::SyncResponse,
};
use tokio::{sync::mpsc, time::sleep};

use crate::{
    account,
    message::{self, Reading},
    protocol::{Command, Commands, Emoji, Event, Events, Settings},
    room,
    sync::Sync,
};

const SIGNATURE_CHECKS: usize = 15;
const WAIT: Duration = Duration::from_secs(30);

type Requests = mpsc::UnboundedReceiver<VerificationRequest>;

pub async fn run(settings: Settings, mut commands: Commands, events: Events) -> Result<()> {
    let client = account::open(&settings).await?;
    if !account::restore(&client, &settings).await? {
        events.send(Event::PasswordNeeded)?;
        let Some(Command::Password { password }) = commands.recv().await else { bail!("no password arrived") };
        account::sign_in(&client, &settings, &password, async || {
            events.send(Event::IdentityLost { user: settings.user.clone() })?;
            let Some(Command::NewIdentity { wanted }) = commands.recv().await else { bail!("no answer arrived") };
            Ok(wanted)
        })
        .await?;
    }
    events.send(Event::SignedIn { user: settings.user.clone() })?;

    let mut sync = Sync::new(client.clone(), events.clone(), None);
    verify_all(&client, &settings.allowed, &mut sync, commands, &events).await?;
    events.send(Event::Done)?;
    Ok(())
}

pub async fn verify_all(
    client: &Client,
    allowed: &BTreeSet<OwnedUserId>,
    sync: &mut Sync,
    mut commands: Commands,
    events: &Events,
) -> Result<()> {
    let past = sync.next(Duration::ZERO).await?;
    for left_over in open_requests(client, &past).await {
        left_over.cancel().await?;
    }
    let (found, mut requests) = mpsc::unbounded_channel();
    let verify_each = async {
        for user in account::unverified(client, allowed).await? {
            forget_old_identity(client, &user).await?;
            events.send(Event::VerificationNeeded { user: user.clone() })?;
            verify(client, &user, &mut requests, &mut commands, events).await?;
            events.send(Event::Verified { user })?;
        }
        Ok(())
    };
    tokio::select! {
        ended = find_requests(client, allowed, sync, events, found) => ended,
        ended = verify_each => ended,
    }
}

async fn forget_old_identity(client: &Client, user: &OwnedUserId) -> Result<()> {
    if let Some(identity) = client.encryption().get_user_identity(user).await? {
        if identity.has_verification_violation() {
            identity.withdraw_verification().await?;
        }
        identity.pin().await?;
    }
    Ok(())
}

async fn verify(
    client: &Client,
    user: &OwnedUserId,
    requests: &mut Requests,
    commands: &mut Commands,
    events: &Events,
) -> Result<()> {
    loop {
        let request = next_request(user, requests).await?;
        let compared = async {
            compare(request, commands, events).await?;
            until_verified(client, user).await
        };
        let Err(error) = compared.await else { return Ok(()) };
        events.send(Event::VerificationFailed { user: user.clone(), problem: error.to_string() })?;
    }
}

async fn next_request(user: &OwnedUserId, requests: &mut Requests) -> Result<VerificationRequest> {
    loop {
        let request = requests.recv().await.context("nobody looks for requests any more")?;
        if request.other_user_id() == user {
            return Ok(request);
        }
        request.cancel().await?;
    }
}

async fn find_requests(
    client: &Client,
    allowed: &BTreeSet<OwnedUserId>,
    sync: &mut Sync,
    events: &Events,
    found: mpsc::UnboundedSender<VerificationRequest>,
) -> Result<()> {
    loop {
        for text in room::answer_invitations(client, allowed).await {
            events.send(Event::Note { text })?;
        }
        let news = sync.next(WAIT).await?;
        for request in open_requests(client, &news).await {
            found.send(request)?;
        }
    }
}

async fn open_requests(client: &Client, news: &SyncResponse) -> Vec<VerificationRequest> {
    let mut open = Vec::new();
    for event in news.rooms.joined.values().flat_map(|room| &room.timeline.events) {
        let Reading::Verification { sender, id } = message::read(client, event).await else { continue };
        let request = client.encryption().get_verification_request(&sender, &id).await;
        open.extend(request.filter(|request| !request.is_done() && !request.is_cancelled()));
    }
    open
}

async fn until_verified(client: &Client, user: &OwnedUserId) -> Result<()> {
    for _ in 0..SIGNATURE_CHECKS {
        if account::unverified(client, [user]).await?.is_empty() {
            return Ok(());
        }
        sleep(Duration::from_secs(1)).await;
    }
    bail!("the homeserver did not keep Lyre's signature")
}

async fn compare(request: VerificationRequest, commands: &mut Commands, events: &Events) -> Result<()> {
    request.accept().await?;
    let mut changes = request.changes();
    loop {
        match request.state() {
            VerificationRequestState::Transitioned { verification: Verification::SasV1(sas), .. } => {
                return compare_emoji(sas, commands, events).await;
            }
            VerificationRequestState::Cancelled(info) => bail!("cancelled: {}", info.reason().trim_end_matches('.')),
            _ => {}
        }
        changes.next().await.context("the verification ended")?;
    }
}

async fn compare_emoji(sas: SasVerification, commands: &mut Commands, events: &Events) -> Result<()> {
    sas.accept().await?;
    let mut changes = sas.changes();
    let mut asked = false;
    loop {
        match sas.state() {
            SasState::KeysExchanged { emojis, .. } if !asked => {
                asked = true;
                let shown = emojis.context("the other app shows numbers instead of emoji")?;
                let emoji = shown
                    .emojis
                    .iter()
                    .map(|emoji| Emoji { symbol: emoji.symbol.to_owned(), name: emoji.description.to_owned() });
                events.send(Event::Compare { user: sas.other_user_id().to_owned(), emoji: emoji.collect() })?;
                let Some(Command::Compared { same }) = commands.recv().await else { bail!("no answer arrived") };
                if !same {
                    sas.mismatch().await?;
                    bail!("the emoji are different");
                }
                sas.confirm().await?;
            }
            SasState::Done { .. } => return Ok(()),
            SasState::Cancelled(info) => bail!("cancelled: {}", info.reason().trim_end_matches('.')),
            _ => {
                changes.next().await.context("the verification ended")?;
            }
        }
    }
}
