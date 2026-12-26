use std::time::Duration;

use anyhow::{Context, Result, bail};
use futures_util::StreamExt;
use matrix_sdk::{
    Client,
    encryption::verification::{
        SasState, SasVerification, Verification, VerificationRequest, VerificationRequestState,
    },
    ruma::OwnedUserId,
};
use tokio::time::sleep;

use crate::{
    account,
    message::{self, Reading},
    protocol::{Command, Commands, Emoji, Event, Events, Settings},
    room,
    sync::Sync,
};

const SIGNATURE_CHECKS: usize = 15;
const WAIT: Duration = Duration::from_secs(30);

pub async fn run(settings: Settings, mut commands: Commands, events: Events) -> Result<()> {
    let client = account::open(&settings).await?;
    if !account::restore(&client, &settings).await? {
        events.send(Event::PasswordNeeded)?;
        let Some(Command::Password { password }) = commands.recv().await else { bail!("no password arrived") };
        account::sign_in(&client, &settings, &password).await?;
    }
    events.send(Event::SignedIn { user: settings.user.clone() })?;

    let mut sync = Sync::new(client.clone(), events.clone(), None);
    sync.next(Duration::ZERO).await?;
    for user in account::unverified(&client, &settings.allowed).await? {
        forget_old_identity(&client, &user).await?;
        events.send(Event::VerificationNeeded { user: user.clone() })?;
        verify(&client, &settings, &user, &mut sync, &mut commands, &events).await?;
        events.send(Event::Verified { user })?;
    }
    events.send(Event::Done)?;
    Ok(())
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
    settings: &Settings,
    user: &OwnedUserId,
    sync: &mut Sync,
    commands: &mut Commands,
    events: &Events,
) -> Result<()> {
    loop {
        let request = next_request(client, settings, user, sync, events).await?;
        let compared = tokio::select! {
            compared = async {
                compare(request, commands, events).await?;
                until_verified(client, user).await
            } => compared,
            stopped = keep_syncing(client, settings, sync, events) => return stopped,
        };
        let problem = match compared {
            Ok(()) => return Ok(()),
            Err(error) => error.to_string(),
        };
        events.send(Event::VerificationFailed { user: user.clone(), problem })?;
    }
}

async fn keep_syncing(client: &Client, settings: &Settings, sync: &mut Sync, events: &Events) -> Result<()> {
    loop {
        sync.next(WAIT).await?;
        answer_invitations(client, settings, events).await?;
    }
}

async fn answer_invitations(client: &Client, settings: &Settings, events: &Events) -> Result<()> {
    for text in room::answer_invitations(client, &settings.allowed).await {
        events.send(Event::Note { text })?;
    }
    Ok(())
}

async fn next_request(
    client: &Client,
    settings: &Settings,
    user: &OwnedUserId,
    sync: &mut Sync,
    events: &Events,
) -> Result<VerificationRequest> {
    loop {
        answer_invitations(client, settings, events).await?;
        let news = sync.next(WAIT).await?;
        for event in news.rooms.joined.values().flat_map(|room| &room.timeline.events) {
            let Reading::Verification { sender, id } = message::read(client, event).await else { continue };
            if sender != *user {
                continue;
            }
            let request = client.encryption().get_verification_request(&sender, &id).await;
            if let Some(request) = request.filter(|request| !request.is_done() && !request.is_cancelled()) {
                return Ok(request);
            }
        }
    }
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
            VerificationRequestState::Cancelled(info) => bail!("cancelled: {}", info.reason()),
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
            SasState::Cancelled(info) => bail!("cancelled: {}", info.reason()),
            _ => {
                changes.next().await.context("the verification ended")?;
            }
        }
    }
}
