use std::{io::Read, path::PathBuf};

use lyre_matrix::{
    media::{self, Downloads, Refused},
    protocol::{Attachment, Kind, Refusal},
};
use matrix_sdk::{
    ruma::{
        event_id,
        events::room::{
            EncryptedFile, ImageInfo,
            message::{
                AudioInfo, AudioMessageEventContent, FileMessageEventContent, ImageMessageEventContent, MessageType,
                RoomMessageEventContent, UnstableVoiceContentBlock,
            },
        },
        owned_mxc_uri, uint,
    },
    test_utils::client::MockClientBuilder,
};
use matrix_sdk_crypto::AttachmentEncryptor;
use tempfile::TempDir;
use tokio::{io::AsyncWriteExt, net::TcpListener};
use wiremock::ResponseTemplate;

use crate::support::World;

const LIMIT: usize = 1000;

fn encrypt(mut bytes: &[u8]) -> (EncryptedFile, Vec<u8>) {
    let mut encryptor = AttachmentEncryptor::new(&mut bytes);
    let mut encrypted = Vec::new();
    encryptor.read_to_end(&mut encrypted).unwrap();
    let keys = encryptor.finish();
    (EncryptedFile::new(owned_mxc_uri!("mxc://example.org/file"), keys.encryption_info, keys.hashes), encrypted)
}

fn photo(file: EncryptedFile) -> ImageMessageEventContent {
    ImageMessageEventContent::encrypted("cat.jpg".into(), file)
}

fn voice(file: EncryptedFile) -> AudioMessageEventContent {
    let mut info = AudioInfo::new();
    info.mimetype = Some("audio/ogg".into());
    info.size = Some(uint!(5));
    let mut voice = AudioMessageEventContent::encrypted("Voice message".into(), file).info(Box::new(info));
    voice.voice = Some(UnstableVoiceContentBlock::new());
    voice
}

async fn pass_on(world: &mut World, messages: Vec<MessageType>) -> Vec<(String, Vec<Attachment>)> {
    let mut sent = Vec::new();
    for (number, message) in messages.into_iter().enumerate() {
        let id = format!("${number}").try_into().unwrap();
        let id: matrix_sdk::ruma::OwnedEventId = id;
        sent.push(world.write(&world.owner, RoomMessageEventContent::new(message), &id).await);
    }
    world.deliver_keys().await;
    world.receive(sent).await;
    world.attachments()
}

async fn fetch(world: &World, reference: &str) -> (Result<(), Refused>, Option<Vec<u8>>) {
    let folder = TempDir::new().unwrap();
    let path = Downloads::open(folder.path()).await.unwrap().path(1);
    let result = media::fetch(&world.lyre, reference, LIMIT, &path).await;
    (result, std::fs::read(path).ok())
}

async fn refusal(world: &World, reference: &str) -> Refusal {
    let (result, written) = fetch(world, reference).await;
    assert_eq!(written, None);
    result.unwrap_err().reason
}

fn reference() -> String {
    let (file, _) = encrypt(b"photo");
    serde_json::to_string(&file).unwrap()
}

#[tokio::test]
async fn passes_on_an_encrypted_photo_and_a_voice_message_and_fetches_them() {
    let mut world = World::new().await;
    world.room().await;
    for (bytes, kind) in [(b"photo", Kind::Photo), (b"voice", Kind::Voice)] {
        let (file, uploaded) = encrypt(bytes);
        let message = match kind {
            Kind::Photo => MessageType::Image(photo(file)),
            _ => MessageType::Audio(voice(file)),
        };
        let passed_on = pass_on(&mut world, vec![message]).await;
        let (text, attachment) = (&passed_on[0].0, &passed_on[0].1[0]);
        assert_eq!((text.as_str(), &attachment.kind), ("", &kind));
        let _download = world
            .server
            .mock_authed_media_download()
            .expect_any_access_token()
            .ok_bytes(uploaded)
            .mount_as_scoped()
            .await;
        let (result, written) = fetch(&world, &attachment.reference).await;
        result.unwrap();
        assert_eq!(written.as_deref(), Some(&bytes[..]));
    }
}

#[tokio::test]
async fn says_what_the_sender_claims_about_an_attachment() {
    let mut world = World::new().await;
    world.room().await;
    let (file, _) = encrypt(b"bytes");
    let mut captioned = photo(file.clone());
    captioned.body = "my cat".into();
    captioned.filename = Some("cat.jpg".into());
    let mut info = ImageInfo::new();
    info.mimetype = Some("image/jpeg".into());
    info.size = Some(uint!(7));
    captioned.info = Some(Box::new(info));
    let music = AudioMessageEventContent::encrypted("song.mp3".into(), file.clone());
    let mut named = FileMessageEventContent::encrypted("letter.pdf".into(), file.clone());
    named.body = "please read".into();
    named.filename = Some("letter.pdf".into());
    let reference = serde_json::to_string(&file).unwrap();
    let messages = vec![
        MessageType::Image(captioned),
        MessageType::Audio(voice(file)),
        MessageType::Audio(music),
        MessageType::File(named),
    ];
    let claims = [
        ("my cat", Kind::Photo, "image/jpeg", 7, None),
        ("", Kind::Voice, "audio/ogg", 5, None),
        ("", Kind::File, "application/octet-stream", 0, Some("song.mp3")),
        ("please read", Kind::File, "application/octet-stream", 0, Some("letter.pdf")),
    ];
    let expected = claims.map(|(text, kind, media_type, size, filename)| {
        let filename = filename.map(str::to_owned);
        let reference = reference.clone();
        (text.to_owned(), vec![Attachment { kind, media_type: media_type.into(), size, filename, reference }])
    });
    assert_eq!(pass_on(&mut world, messages).await, expected);
}

#[tokio::test]
async fn never_passes_on_a_photo_from_a_device_that_the_owner_has_not_signed() {
    let mut world = World::new().await;
    world.room().await;
    let laptop = world.unsigned_device().await;
    let (file, _) = encrypt(b"photo");
    let message = RoomMessageEventContent::new(MessageType::Image(photo(file)));
    let sent = world.write(&laptop, message, event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!(world.ignored(), 1);
}

#[tokio::test]
async fn never_passes_on_a_photo_that_the_homeserver_could_swap() {
    let mut world = World::new().await;
    world.room().await;
    let open = ImageMessageEventContent::plain("cat.jpg".into(), owned_mxc_uri!("mxc://example.org/cat"));
    let message = RoomMessageEventContent::new(MessageType::Image(open));
    let sent = world.write(&world.owner, message, event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!(world.ignored(), 1);
}

#[tokio::test]
async fn stops_reading_an_attachment_as_soon_as_it_is_too_large() {
    let server = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let client = MockClientBuilder::new(Some(&format!("http://{}", server.local_addr().unwrap()))).build().await;
    let _endless = tokio::spawn(async move {
        let (mut connection, _) = server.accept().await.unwrap();
        let chunk = [b"HTTP/1.1 200 OK\r\ntransfer-encoding: chunked\r\n\r\n3e9\r\n", &[0; 1001][..]].concat();
        connection.write_all(&chunk).await.unwrap();
        std::future::pending::<()>().await;
    });
    let refused = media::fetch(&client, &reference(), LIMIT, &PathBuf::from("/nowhere/1")).await.unwrap_err();
    assert_eq!(refused.reason, Refusal::TooLarge);
}

#[tokio::test]
async fn refuses_an_attachment_that_is_too_large() {
    let world = World::new().await;
    let reference = reference();
    world.server.mock_authed_media_download().expect_any_access_token().ok_bytes(vec![0; LIMIT + 1]).mount().await;
    assert_eq!(refusal(&world, &reference).await, Refusal::TooLarge);
}

#[tokio::test]
async fn knows_that_an_attachment_is_gone() {
    let world = World::new().await;
    let reference = reference();
    let missing =
        ResponseTemplate::new(404).set_body_raw(r#"{"errcode":"M_NOT_FOUND","error":"no"}"#, "application/json");
    world.server.mock_authed_media_download().expect_any_access_token().respond_with(missing).mount().await;
    assert_eq!(refusal(&world, &reference).await, Refusal::Gone);
}

#[tokio::test]
async fn takes_an_attachment_that_was_changed_for_one_that_is_gone() {
    let world = World::new().await;
    let reference = reference();
    world.server.mock_authed_media_download().expect_any_access_token().ok_bytes(b"other".to_vec()).mount().await;
    assert_eq!(refusal(&world, &reference).await, Refusal::Gone);
}

#[tokio::test]
async fn takes_a_reference_that_it_cannot_read_for_one_that_is_gone() {
    assert_eq!(refusal(&World::new().await, "{}").await, Refusal::Gone);
}

#[tokio::test]
async fn may_fetch_an_attachment_later_that_the_homeserver_refuses_now() {
    let world = World::new().await;
    let reference = reference();
    let refused =
        ResponseTemplate::new(403).set_body_raw(r#"{"errcode":"M_FORBIDDEN","error":"no"}"#, "application/json");
    world.server.mock_authed_media_download().expect_any_access_token().respond_with(refused).mount().await;
    assert_eq!(refusal(&world, &reference).await, Refusal::Later);
}

#[tokio::test]
async fn may_fetch_an_attachment_later_that_it_cannot_write_now() {
    let world = World::new().await;
    let (file, uploaded) = encrypt(b"photo");
    world.server.mock_authed_media_download().expect_any_access_token().ok_bytes(uploaded).mount().await;
    let reference = serde_json::to_string(&file).unwrap();
    let missing = PathBuf::from("/nowhere/1");
    let refused = media::fetch(&world.lyre, &reference, LIMIT, &missing).await.unwrap_err();
    assert_eq!(refused.reason, Refusal::Later);
}

#[tokio::test]
async fn deletes_what_an_earlier_run_has_left() {
    let folder = TempDir::new().unwrap();
    let left = Downloads::open(folder.path()).await.unwrap().path(1);
    std::fs::write(&left, "old").unwrap();
    Downloads::open(folder.path()).await.unwrap();
    assert!(!left.exists());
}
