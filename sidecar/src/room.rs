use std::collections::BTreeSet;

use anyhow::{Context, Result, bail};
use matrix_sdk::{
    Client, Room, RoomMemberships,
    ruma::{OwnedEventId, OwnedTransactionId, OwnedUserId, events::room::message::RoomMessageEventContent},
};

use crate::markdown;

pub enum Trouble {
    Unencrypted,
    Others,
    Alone,
}

impl Trouble {
    pub fn reason(&self) -> &'static str {
        match self {
            Self::Unencrypted => "it is not encrypted",
            Self::Others => "someone in it is not allowed",
            Self::Alone => "everyone else has left",
        }
    }

    pub fn farewell(&self) -> Option<&'static str> {
        match self {
            Self::Unencrypted => Some("I only talk in encrypted rooms, so I'm leaving this one."),
            Self::Others => {
                Some("Other people can read what I say here, so I'm leaving. Write to me in a room of our own.")
            }
            Self::Alone => None,
        }
    }
}

pub async fn trouble(room: &Room, allowed: &BTreeSet<OwnedUserId>) -> Result<Option<Trouble>> {
    let members = room.members(RoomMemberships::JOIN | RoomMemberships::INVITE).await?;
    let mut others: Vec<OwnedUserId> = members.iter().map(|member| member.user_id().to_owned()).collect();
    others.retain(|id| id != room.own_user_id());
    if others.is_empty() {
        return Ok(Some(Trouble::Alone));
    }
    if !others.iter().all(|id| allowed.contains(id)) {
        return Ok(Some(Trouble::Others));
    }
    Ok(if encrypted(room).await? { None } else { Some(Trouble::Unencrypted) })
}

pub async fn leave(room: &Room, trouble: &Trouble) -> Result<()> {
    if let Some(farewell) = trouble.farewell() {
        let _ = room.send(RoomMessageEventContent::text_plain(farewell)).await;
    }
    room.leave().await.context("leaving a room failed")
}

pub fn text(text: &str) -> RoomMessageEventContent {
    RoomMessageEventContent::text_html(text, markdown::to_html(text))
}

pub async fn send(
    room: &Room,
    content: RoomMessageEventContent,
    transaction: OwnedTransactionId,
) -> Result<OwnedEventId> {
    if !encrypted(room).await? {
        bail!("the room is not encrypted");
    }
    let sent = room.send(content).with_transaction_id(transaction).await?;
    Ok(sent.response.event_id)
}

async fn encrypted(room: &Room) -> Result<bool> {
    Ok(room.latest_encryption_state().await?.is_encrypted())
}

pub async fn answer_invitations(client: &Client, allowed: &BTreeSet<OwnedUserId>) -> Vec<String> {
    let mut problems = Vec::new();
    for room in client.invited_rooms() {
        let answered = async {
            let inviter = room.invite_details().await?.inviter_id;
            if allowed.contains(&inviter) {
                room.join().await?;
                return anyhow::Ok(None);
            }
            room.leave().await?;
            Ok(Some("turned down an invitation from someone who is not allowed".to_owned()))
        };
        match answered.await {
            Ok(note) => problems.extend(note),
            Err(error) => problems.push(format!("answering an invitation failed: {error}")),
        }
    }
    problems
}
