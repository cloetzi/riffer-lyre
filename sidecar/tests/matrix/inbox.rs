use lyre_matrix::{
    message::{self, Reading},
    room,
    serve::{self, Content, Outcome},
};
use matrix_sdk::ruma::{
    EventId, event_id,
    events::{
        relation::{InReplyTo, Reply},
        room::{
            ImageInfo,
            message::{
                LocationMessageEventContent, MessageType, Relation, ReplacementMetadata, RoomMessageEventContent,
            },
        },
        sticker::StickerEventContent,
    },
    owned_event_id, owned_mxc_uri,
    serde::Raw,
};
use matrix_sdk_test::event_factory::EventFactory;

use crate::support::{World, allowed, lyre_id, owner_id, stranger_id, the_room, verification_request};

fn text(body: &str) -> RoomMessageEventContent {
    RoomMessageEventContent::text_plain(body)
}

#[tokio::test]
async fn passes_on_what_the_verified_owner_writes() {
    let mut world = World::new().await;
    world.room().await;
    let sent = world.write(&world.owner, text("hello"), event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!(world.messages(), ["hello"]);
}

#[tokio::test]
async fn never_passes_on_what_a_device_wrote_that_the_owner_has_not_signed() {
    let mut world = World::new().await;
    world.room().await;
    let laptop = world.unsigned_device().await;
    let sent = world.write(&laptop, text("forged"), event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!(world.ignored(), 1);
}

#[tokio::test]
async fn never_passes_on_what_someone_wrote_whose_emoji_were_not_compared() {
    let mut world = World::unverified().await;
    world.room().await;
    let sent = world.write(&world.owner, text("hello"), event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!(world.ignored(), 1);
}

#[tokio::test]
async fn never_passes_on_an_unencrypted_message_in_an_encrypted_room() {
    let mut world = World::new().await;
    world.room().await;
    let forged = EventFactory::new().sender(owner_id()).text_msg("forged").event_id(event_id!("$1"));
    world.receive(vec![forged.into_raw_sync()]).await;
    assert_eq!(world.ignored(), 1);
}

#[tokio::test]
async fn sees_a_verification_request_that_is_not_encrypted_because_element_sends_it_so() {
    let world = World::new().await;
    let event = verification_request().event_id(event_id!("$1")).into_event();
    let expected = Reading::Verification { sender: owner_id().into(), id: owned_event_id!("$1") };
    assert_eq!(message::read(&world.lyre, &event).await, expected);
}

#[tokio::test]
async fn passes_on_a_message_once_its_key_arrives() {
    let mut world = World::new().await;
    world.room().await;
    let sent = world.write(&world.owner, text("early"), event_id!("$1")).await;
    world.receive(vec![sent]).await;
    assert_eq!((world.messages().len(), world.inbox.settled()), (0, false));
    world.deliver_keys().await;
    world.receive_nothing().await;
    assert_eq!((world.messages(), world.inbox.settled()), (vec!["early".to_owned()], true));
}

#[tokio::test]
async fn says_once_that_it_cannot_read_what_was_written_before_it_signed_in() {
    let mut world = World::new().await;
    world.room().await;
    let mut old = Vec::new();
    for id in [event_id!("$1"), event_id!("$2")] {
        let sent = world.write(&world.owner, text("old"), id).await;
        let mut event = sent.deserialize_as::<serde_json::Value>().unwrap();
        event["origin_server_ts"] = 1000.into();
        old.push(Raw::new(&event).unwrap().cast_unchecked());
    }
    world.receive(old).await;
    assert_eq!((world.messages().len(), world.answers().await, world.inbox.settled()), (0, 3, true));
}

#[tokio::test]
async fn passes_on_a_message_once_the_room_can_be_checked() {
    let mut world = World::new().await;
    let both = [owner_id(), lyre_id()];
    world.members(&world.owner, &both, true).await;
    world.enter(&world.lyre, &both, true).await;
    let sent = world.write(&world.owner, text("hello"), event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!((world.messages().len(), world.inbox.settled()), (0, false));
    let _members = world.answer_members(&both).await;
    world.receive_nothing().await;
    assert_eq!((world.messages(), world.inbox.settled()), (vec!["hello".to_owned()], true));
}

#[tokio::test]
async fn says_what_a_message_replies_to_without_the_copy_that_some_apps_put_in_front() {
    let mut world = World::new().await;
    world.room().await;
    let copied = "> <@lyre:example.org> The page says:\n> pay now\n>\n> or later\n\nyes, that one";
    let mut sent = Vec::new();
    for (id, body) in [("$1", copied), ("$2", "yes, that one"), ("$3", "> pay now\n\nno"), ("$4", "> <b> is bold")] {
        let mut reply = text(body);
        reply.relates_to = Some(Relation::Reply(Reply::new(InReplyTo::new(owned_event_id!("$0")))));
        sent.push(world.write(&world.owner, reply, &EventId::parse(id).unwrap()).await);
    }
    world.deliver_keys().await;
    world.receive(sent).await;
    let read = ["yes, that one", "yes, that one", "> pay now\n\nno", "> <b> is bold"];
    assert_eq!(world.replies(), read.map(|text| (text.to_owned(), Some(owned_event_id!("$0")))));
}

#[tokio::test]
async fn takes_text_for_the_owners_words_that_only_looks_like_a_copy() {
    let mut world = World::new().await;
    world.room().await;
    let body = "> <@friend:example.org> See you\n\nWhat does this mean?";
    let sent = world.write(&world.owner, text(body), event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!(world.replies(), [(body.to_owned(), None)]);
}

#[tokio::test]
async fn ignores_edits() {
    let mut world = World::new().await;
    world.room().await;
    let edit = text("changed").make_replacement(ReplacementMetadata::new(owned_event_id!("$0"), None));
    let sent = world.write(&world.owner, edit, event_id!("$1")).await;
    world.deliver_keys().await;
    world.receive(vec![sent]).await;
    assert_eq!((world.messages().len(), world.answers().await), (0, 1));
}

#[tokio::test]
async fn answers_what_it_cannot_read_without_passing_it_on() {
    let mut world = World::new().await;
    world.room().await;
    let place = LocationMessageEventContent::new("here".into(), "geo:1,2".into());
    let place = RoomMessageEventContent::new(MessageType::Location(place));
    let sticker = StickerEventContent::new("cat".into(), ImageInfo::new(), owned_mxc_uri!("mxc://example.org/cat"));
    let sent = vec![
        world.write(&world.owner, place, event_id!("$1")).await,
        world.write(&world.owner, sticker, event_id!("$2")).await,
    ];
    world.deliver_keys().await;
    world.receive(sent).await;
    assert_eq!((world.messages().len(), world.answers().await), (0, 4));
}

#[tokio::test]
async fn joins_when_the_owner_invites() {
    let mut world = World::new().await;
    world.receive_invitation(owner_id()).await;
    assert_eq!((world.requests("/join").await, world.requests("/leave").await), (1, 0));
}

#[tokio::test]
async fn turns_down_a_stranger() {
    let mut world = World::new().await;
    world.receive_invitation(stranger_id()).await;
    assert_eq!((world.requests("/join").await, world.requests("/leave").await), (0, 1));
}

#[tokio::test]
async fn leaves_a_room_with_a_third_person_and_reads_nothing_in_it() {
    let mut world = World::new().await;
    world.room().await;
    let sent = world.write(&world.owner, text("secret"), event_id!("$1")).await;
    world.deliver_keys().await;
    world.members(&world.lyre, &[owner_id(), lyre_id(), stranger_id()], true).await;
    world.receive(vec![sent]).await;
    assert!(world.messages().is_empty() && world.inbox.settled());
    assert_eq!(world.requests("/leave").await, 1);
}

#[tokio::test]
async fn leaves_an_unencrypted_room() {
    let mut world = World::new().await;
    world.members(&world.lyre, &[owner_id(), lyre_id()], false).await;
    let sent = EventFactory::new().sender(owner_id()).text_msg("open").event_id(event_id!("$1"));
    world.receive(vec![sent.into_raw_sync()]).await;
    assert!(world.messages().is_empty());
    assert_eq!(world.requests("/leave").await, 1);
}

#[tokio::test]
async fn sends_an_answer_encrypted() {
    let world = World::new().await;
    world.room().await;
    let (sent, mock) = world.server.mock_room_send().ok_with_capture(event_id!("$1"), lyre_id());
    mock.mount().await;
    let outcome =
        serve::answer(&world.lyre, &allowed(), the_room(), Content::Text("**hi**".into()), "t1".into()).await.unwrap();
    assert_eq!(outcome, Outcome::Sent(owned_event_id!("$1")));
    let sent = sent.await.unwrap().json().get().to_owned();
    assert_eq!(world.requests("/send/m.room.encrypted/t1").await, 1);
    assert!(sent.contains("m.room.encrypted") && !sent.contains("**hi**"), "{sent}");
}

#[tokio::test]
async fn does_not_answer_once_a_third_person_came_in() {
    let world = World::new().await;
    world.members(&world.lyre, &[owner_id(), lyre_id(), stranger_id()], true).await;
    world.server.mock_room_leave().expect_any_access_token().ok(the_room()).mount().await;
    let outcome =
        serve::answer(&world.lyre, &allowed(), the_room(), Content::Text("secret".into()), "t1".into()).await.unwrap();
    assert_eq!(outcome, Outcome::RoomGone("Lyre left the room, because someone in it is not allowed".into()));
    assert_eq!(world.requests("/leave").await, 1);
}

#[tokio::test]
async fn knows_that_a_text_can_never_arrive_in_a_room_that_it_has_left() {
    let world = World::new().await;
    world.room().await;
    world.server.mock_room_leave().expect_any_access_token().ok(the_room()).mount().await;
    world.lyre.get_room(the_room()).unwrap().leave().await.unwrap();
    let outcome =
        serve::answer(&world.lyre, &allowed(), the_room(), Content::Text("hi".into()), "t1".into()).await.unwrap();
    assert_eq!(outcome, Outcome::RoomGone("Lyre is not in the room".into()));
}

#[tokio::test]
async fn keeps_a_text_for_a_room_that_it_is_about_to_join() {
    let mut world = World::new().await;
    world.receive_invitation(owner_id()).await;
    let refused =
        serve::answer(&world.lyre, &allowed(), the_room(), Content::Text("hi".into()), "t1".into()).await.unwrap_err();
    assert_eq!(refused.to_string(), "Lyre has not joined the room yet");
}

#[tokio::test]
async fn sends_nothing_in_an_unencrypted_room() {
    let world = World::new().await;
    world.members(&world.lyre, &[owner_id(), lyre_id()], false).await;
    let refused =
        room::send(&world.lyre.get_room(the_room()).unwrap(), room::text("secret"), "t1".into()).await.unwrap_err();
    assert_eq!(refused.to_string(), "the room is not encrypted");
    assert_eq!(world.answers().await, 0);
}
