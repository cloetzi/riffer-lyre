use matrix_sdk::{
    Client,
    deserialized_responses::{AlgorithmInfo, EncryptionInfo, TimelineEvent, TimelineEventKind, VerificationState},
    ruma::{
        OwnedEventId, OwnedUserId, UInt,
        events::{
            AnySyncMessageLikeEvent, AnySyncTimelineEvent, SyncMessageLikeEvent,
            room::{
                MediaSource,
                message::{MessageType, OriginalSyncRoomMessageEvent, Relation},
            },
        },
    },
};

use crate::protocol::{Attachment, Kind};

#[derive(Debug, PartialEq)]
pub enum Reading {
    Nothing,
    Message {
        sender: OwnedUserId,
        id: OwnedEventId,
        sent_at_ms: u64,
        text: String,
        reply_to: Option<OwnedEventId>,
        attachments: Vec<Attachment>,
    },
    Verification {
        sender: OwnedUserId,
        id: OwnedEventId,
    },
    Unreadable,
    KeyMissing,
    TooOld,
    Untrusted,
}

pub async fn read(client: &Client, event: &TimelineEvent) -> Reading {
    match (&event.kind, sent(event)) {
        (_, Some(Sent::Message(message))) if is_verification(&message) => content(*message),
        (TimelineEventKind::Decrypted(decrypted), Some(sent)) => {
            if !verified(client, &decrypted.encryption_info).await {
                return Reading::Untrusted;
            }
            match sent {
                Sent::Message(message) => content(*message),
                Sent::Sticker => Reading::Unreadable,
            }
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

enum Sent {
    Message(Box<OriginalSyncRoomMessageEvent>),
    Sticker,
}

fn sent(event: &TimelineEvent) -> Option<Sent> {
    match event.raw().deserialize().ok()? {
        AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(SyncMessageLikeEvent::Original(
            message,
        ))) => Some(Sent::Message(Box::new(message))),
        AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::Sticker(SyncMessageLikeEvent::Original(_))) => {
            Some(Sent::Sticker)
        }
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
    let (body, attached) = match message.content.msgtype {
        MessageType::Text(text) => (text.body, None),
        MessageType::Emote(emote) => (emote.body, None),
        MessageType::Image(image) => {
            let (media_type, size) = image.info.map(|info| (info.mimetype, info.size)).unwrap_or_default();
            (caption(image.body, image.filename), Some((Kind::Photo, image.source, media_type, size)))
        }
        MessageType::Audio(audio) => {
            let kind = if audio.voice.is_some() { Kind::Voice } else { Kind::File };
            let (media_type, size) = audio.info.map(|info| (info.mimetype, info.size)).unwrap_or_default();
            (caption(audio.body, audio.filename), Some((kind, audio.source, media_type, size)))
        }
        MessageType::File(file) => {
            let (media_type, size) = file.info.map(|info| (info.mimetype, info.size)).unwrap_or_default();
            (caption(file.body, file.filename), Some((Kind::File, file.source, media_type, size)))
        }
        MessageType::Notice(_) => return Reading::Nothing,
        MessageType::VerificationRequest(_) => {
            return Reading::Verification { sender: message.sender, id: message.event_id };
        }
        _ => return Reading::Unreadable,
    };
    let Ok(attachments) = attached
        .into_iter()
        .map(|(kind, source, media_type, size)| attachment(kind, source, media_type, size))
        .collect()
    else {
        return Reading::Untrusted;
    };
    let text = if reply_to.is_some() { without_copy(&body).to_owned() } else { body };
    Reading::Message {
        sender: message.sender,
        id: message.event_id,
        sent_at_ms: message.origin_server_ts.get().into(),
        text,
        reply_to,
        attachments,
    }
}

fn caption(body: String, filename: Option<String>) -> String {
    if filename.is_some_and(|name| name != body) { body } else { String::new() }
}

struct Unprotected;

fn attachment(
    kind: Kind,
    source: MediaSource,
    media_type: Option<String>,
    size: Option<UInt>,
) -> Result<Attachment, Unprotected> {
    let MediaSource::Encrypted(file) = source else { return Err(Unprotected) };
    Ok(Attachment {
        kind,
        media_type: media_type.unwrap_or_else(|| "application/octet-stream".into()),
        size: size.map_or(0, u64::from),
        reference: serde_json::to_string(&file).expect("a file is always valid JSON"),
    })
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
