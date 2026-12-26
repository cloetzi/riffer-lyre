use matrix_sdk::{
    Client,
    deserialized_responses::{AlgorithmInfo, EncryptionInfo, TimelineEvent, TimelineEventKind, VerificationState},
    ruma::{
        OwnedEventId, OwnedUserId,
        events::{
            AnySyncMessageLikeEvent, AnySyncTimelineEvent, SyncMessageLikeEvent,
            room::message::{MessageType, OriginalSyncRoomMessageEvent, Relation},
        },
    },
};

#[derive(Debug, PartialEq)]
pub enum Reading {
    Nothing,
    Text { sender: OwnedUserId, id: OwnedEventId, sent_at_ms: u64, text: String, reply_to: Option<OwnedEventId> },
    Verification { sender: OwnedUserId, id: OwnedEventId },
    NotText,
    KeyMissing,
    TooOld,
    Untrusted,
}

pub async fn read(client: &Client, event: &TimelineEvent) -> Reading {
    let message = message(event);
    match (&event.kind, message) {
        (_, Some(message)) if is_verification(&message) => content(message),
        (TimelineEventKind::Decrypted(decrypted), Some(message)) => {
            if verified(client, &decrypted.encryption_info).await { content(message) } else { Reading::Untrusted }
        }
        (TimelineEventKind::UnableToDecrypt { utd_info, .. }, _) if utd_info.reason.is_missing_room_key() => {
            if before_sign_in(client, event).await {
                Reading::TooOld
            } else {
                Reading::KeyMissing
            }
        }
        (TimelineEventKind::UnableToDecrypt { .. }, _) | (TimelineEventKind::PlainText { .. }, Some(_)) => {
            Reading::Untrusted
        }
        (_, None) => Reading::Nothing,
    }
}

async fn before_sign_in(client: &Client, event: &TimelineEvent) -> bool {
    let device = client.encryption().get_own_device().await.ok().flatten();
    device.zip(event.timestamp()).is_some_and(|(device, sent_at)| sent_at < device.first_time_seen_ts())
}

fn message(event: &TimelineEvent) -> Option<OriginalSyncRoomMessageEvent> {
    match event.raw().deserialize().ok()? {
        AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(SyncMessageLikeEvent::Original(
            message,
        ))) => Some(message),
        _ => None,
    }
}

fn is_verification(message: &OriginalSyncRoomMessageEvent) -> bool {
    matches!(message.content.msgtype, MessageType::VerificationRequest(_))
}

fn content(message: OriginalSyncRoomMessageEvent) -> Reading {
    if matches!(message.content.relates_to, Some(Relation::Replacement(_))) {
        return Reading::Nothing;
    }
    let reply_to = match message.content.relates_to {
        Some(Relation::Reply(reply)) => Some(reply.in_reply_to.event_id),
        _ => None,
    };
    let body = match message.content.msgtype {
        MessageType::Text(text) => text.body,
        MessageType::Emote(emote) => emote.body,
        MessageType::Notice(_) => return Reading::Nothing,
        MessageType::VerificationRequest(_) => {
            return Reading::Verification { sender: message.sender, id: message.event_id };
        }
        _ => return Reading::NotText,
    };
    let text = if reply_to.is_some() { without_copy(&body).to_owned() } else { body };
    Reading::Text {
        sender: message.sender,
        id: message.event_id,
        sent_at_ms: message.origin_server_ts.get().into(),
        text,
        reply_to,
    }
}

fn without_copy(reply: &str) -> &str {
    if !reply.starts_with("> <") && !reply.starts_with("> * <") {
        return reply;
    }
    let mut rest = reply;
    while rest.starts_with('>') {
        let Some((_, after)) = rest.split_once('\n') else { return reply };
        rest = after;
    }
    rest.strip_prefix('\n').unwrap_or(rest)
}

async fn verified(client: &Client, info: &EncryptionInfo) -> bool {
    if info.verification_state == VerificationState::Verified {
        return true;
    }
    let Some(device) = &info.sender_device else { return false };
    let Ok(Some(device)) = client.encryption().get_device(&info.sender, device).await else { return false };
    let AlgorithmInfo::MegolmV1AesSha2 { curve25519_key, .. } = &info.algorithm_info else { return false };
    device.is_verified_with_cross_signing()
        && device.curve25519_key().is_some_and(|key| key.to_base64() == *curve25519_key)
}
