use std::{io::Read, path::Path, time::Duration};

use lyre_matrix::{
    protocol::Upload,
    serve::{self, Content, Outcome},
};
use matrix_sdk::ruma::{
    UInt, event_id,
    events::room::{
        MediaSource,
        message::{MessageType, RoomMessageEventContent},
    },
    mxc_uri, owned_event_id, uint,
};
use matrix_sdk_crypto::{AttachmentDecryptor, MediaEncryptionInfo};
use tempfile::TempDir;
use wiremock::{Mock, ResponseTemplate, matchers::path_regex};

use crate::support::{World, allowed, lyre_id, owner_id, stranger_id, the_room};

const PNG: &[u8] = b"\x89PNG\r\n\x1a\npixels";

async fn world_that_takes(max_bytes: UInt) -> World {
    let world = World::new().await;
    world.room().await;
    world.server.mock_authenticated_media_config().expect_any_access_token().ok(max_bytes).mount().await;
    world
}

async fn send(world: &World, path: &Path) -> anyhow::Result<Outcome> {
    let file = Upload { path: path.into(), filename: "hikes.csv".into(), caption: Some("Your **hikes**".into()) };
    serve::answer(&world.lyre, &allowed(), the_room(), Content::File(file), "t1".into()).await
}

async fn send_bytes(world: &World, bytes: &[u8]) -> anyhow::Result<Outcome> {
    let folder = TempDir::new().unwrap();
    let path = folder.path().join("1");
    std::fs::write(&path, bytes).unwrap();
    send(world, &path).await
}

async fn arrived(bytes: &[u8]) -> (MessageType, Vec<u8>) {
    let world = world_that_takes(uint!(1000)).await;
    let (uploaded, upload) =
        world.server.mock_upload().expect_any_access_token().ok_with_capture(mxc_uri!("mxc://example.org/file"));
    upload.mount().await;
    let (sent, mock) = world.server.mock_room_send().ok_with_capture(event_id!("$1"), lyre_id());
    mock.mount().await;
    assert_eq!(send_bytes(&world, bytes).await.unwrap(), Outcome::Sent(owned_event_id!("$1")));
    assert_eq!(world.requests("/send/m.room.encrypted/t1").await, 1);
    let content: RoomMessageEventContent = world.read_as_owner(sent.await.unwrap()).await;
    (content.msgtype, uploaded.await.unwrap())
}

fn decrypted(source: MediaSource, mut uploaded: &[u8]) -> Vec<u8> {
    let MediaSource::Encrypted(file) = source else { panic!("the file is not encrypted") };
    let keys = MediaEncryptionInfo { encryption_info: file.info, hashes: file.hashes };
    let mut bytes = Vec::new();
    AttachmentDecryptor::new(&mut uploaded, keys).unwrap().read_to_end(&mut bytes).unwrap();
    bytes
}

#[tokio::test]
async fn sends_a_file_that_only_the_room_can_read() {
    let (message, uploaded) = arrived(b"peak,km\n").await;
    let MessageType::File(file) = message else { panic!("not a file: {message:?}") };
    assert_eq!((file.filename(), file.caption()), ("hikes.csv", Some("Your **hikes**")));
    assert_ne!(uploaded, b"peak,km\n");
    assert_eq!(decrypted(file.source, &uploaded), b"peak,km\n");
}

#[tokio::test]
async fn sends_an_image_as_one_whatever_its_name_is() {
    for (bytes, media_type) in [
        (PNG, "image/png"),
        (b"\xff\xd8\xff\xe0", "image/jpeg"),
        (b"GIF89a", "image/gif"),
        (b"RIFF1234WEBPVP8 ", "image/webp"),
    ] {
        let (message, uploaded) = arrived(bytes).await;
        let MessageType::Image(image) = message else { panic!("not an image: {message:?}") };
        assert_eq!(image.info.unwrap().mimetype.as_deref(), Some(media_type));
        assert_eq!(decrypted(image.source, &uploaded), bytes);
    }
}

#[tokio::test]
async fn knows_that_the_homeserver_takes_no_file_of_this_size() {
    let world = world_that_takes(uint!(5)).await;
    let outcome = send_bytes(&world, PNG).await.unwrap();
    assert!(matches!(outcome, Outcome::TooLarge(_)), "{outcome:?}");
    assert_eq!(world.requests("/media/v3/upload").await, 0);
}

async fn refused(status: u16, code: &str) -> anyhow::Result<Outcome> {
    let world = world_that_takes(uint!(1000)).await;
    let body = format!(r#"{{"errcode":"{code}","error":"no"}}"#);
    let refusal = ResponseTemplate::new(status).set_body_raw(body, "application/json");
    Mock::given(path_regex("/media/v3/upload$")).respond_with(refusal).mount(world.server.server()).await;
    send_bytes(&world, PNG).await
}

#[tokio::test]
async fn may_send_a_file_later_unless_it_was_refused_for_its_size() {
    assert!(matches!(refused(413, "M_TOO_LARGE").await.unwrap(), Outcome::TooLarge(_)));
    assert!(refused(403, "M_FORBIDDEN").await.is_err());
}

#[tokio::test]
async fn says_that_it_cannot_read_a_file() {
    let world = World::new().await;
    world.room().await;
    let refused = send(&world, Path::new("/nowhere/1")).await.unwrap_err();
    assert_eq!(refused.to_string(), "the file cannot be read");
}

#[tokio::test]
async fn uploads_nothing_for_an_unencrypted_room() {
    let world = World::new().await;
    world.members(&world.lyre, &[owner_id(), lyre_id()], false).await;
    world.server.mock_room_leave().expect_any_access_token().ok(the_room()).mount().await;
    let outcome = send_bytes(&world, PNG).await.unwrap();
    assert_eq!(outcome, Outcome::RoomGone("Lyre left the room, because it is not encrypted".into()));
    assert_eq!(world.requests("/media/v3/upload").await, 0);
}

#[tokio::test]
async fn sends_nothing_when_a_third_person_came_in_during_the_upload() {
    let world = world_that_takes(uint!(1000)).await;
    let uploaded = ResponseTemplate::new(200)
        .set_body_raw(r#"{"content_uri":"mxc://example.org/file"}"#, "application/json")
        .set_delay(Duration::from_millis(500));
    Mock::given(path_regex("/media/v3/upload$")).respond_with(uploaded).mount(world.server.server()).await;
    world.server.mock_room_leave().expect_any_access_token().ok(the_room()).mount().await;
    let joining = async {
        tokio::time::sleep(Duration::from_millis(200)).await;
        world.members(&world.lyre, &[owner_id(), lyre_id(), stranger_id()], true).await;
    };
    let (outcome, ()) = tokio::join!(send_bytes(&world, PNG), joining);
    let problem = "Lyre left the room, because someone in it is not allowed";
    assert_eq!(outcome.unwrap(), Outcome::RoomGone(problem.into()));
    assert_eq!(world.requests("/media/v3/upload").await, 1);
}
