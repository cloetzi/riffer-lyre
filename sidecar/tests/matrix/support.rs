use std::{
    collections::BTreeSet,
    sync::{Arc, Mutex},
    time::Duration,
};

use lyre_matrix::{
    account,
    protocol::{Attachment, Event},
    serve::Inbox,
};
use matrix_sdk::{
    Client, Room,
    encryption::EncryptionSettings,
    ruma::{
        DeviceId, EventId, OwnedEventId, OwnedUserId, RoomId, UserId, device_id,
        events::{
            AnySyncTimelineEvent, MessageLikeEventContent,
            key::verification::VerificationMethod,
            room::member::MembershipState,
            room::message::{KeyVerificationRequestEventContent, MessageType, RoomMessageEventContent},
        },
        room_id,
        serde::Raw,
        user_id,
    },
    test_utils::mocks::{MatrixMockServer, encryption::PendingToDeviceMessages},
};
use matrix_sdk_test::{
    InvitedRoomBuilder, JoinedRoomBuilder,
    event_factory::{EventBuilder, EventFactory},
};
use tokio::sync::mpsc;
use wiremock::MockGuard;

pub fn the_room() -> &'static RoomId {
    room_id!("!room:example.org")
}

pub fn owner_id() -> &'static UserId {
    user_id!("@owner:example.org")
}

pub fn lyre_id() -> &'static UserId {
    user_id!("@lyre:example.org")
}

pub fn stranger_id() -> &'static UserId {
    user_id!("@stranger:example.org")
}

pub fn verification_request() -> EventBuilder<RoomMessageEventContent> {
    let methods = vec![VerificationMethod::SasV1];
    let content =
        KeyVerificationRequestEventContent::new("verify".into(), methods, "OWNERPHONE".into(), lyre_id().into());
    EventFactory::new()
        .sender(owner_id())
        .event(RoomMessageEventContent::new(MessageType::VerificationRequest(content)))
}

pub struct World {
    pub server: MatrixMockServer,
    pub owner: Client,
    pub lyre: Client,
    pub inbox: Inbox,
    keys: Arc<Mutex<PendingToDeviceMessages>>,
    events: mpsc::UnboundedReceiver<Event>,
    _keys_guard: MockGuard,
}

pub fn allowed() -> BTreeSet<OwnedUserId> {
    BTreeSet::from([owner_id().to_owned()])
}

pub async fn device(server: &MatrixMockServer, user: &UserId, device: &DeviceId, signed: bool) -> Client {
    let encryption = EncryptionSettings { auto_enable_cross_signing: signed, ..Default::default() };
    server
        .client_builder_for_crypto_end_to_end(user, device)
        .on_builder(|builder| {
            let builder = builder.with_encryption_settings(encryption);
            if user == lyre_id() { account::trusting_signed_devices(builder) } else { builder }
        })
        .build()
        .await
}

impl World {
    pub async fn new() -> Self {
        let world = Self::unverified().await;
        let identity = world.lyre.encryption().request_user_identity(owner_id()).await.unwrap().unwrap();
        identity.verify().await.unwrap();
        assert!(account::unverified(&world.lyre, [&owner_id().to_owned()]).await.unwrap().is_empty());
        world
    }

    pub async fn unverified() -> Self {
        let server = MatrixMockServer::new().await;
        server.mock_crypto_endpoints_preset().await;
        let owner = device(&server, owner_id(), device_id!("OWNERPHONE"), true).await;
        let lyre = device(&server, lyre_id(), device_id!("LYRE"), true).await;
        for client in [&owner, &lyre] {
            client.encryption().wait_for_e2ee_initialization_tasks().await;
        }
        server.exchange_e2ee_identities(&owner, &lyre).await;
        let keys = Arc::default();
        let keys_guard = server.capture_put_to_device_traffic(Arc::clone(&keys)).await;
        let (sender, events) = mpsc::unbounded_channel();
        let inbox = Inbox::new(lyre.clone(), allowed(), sender);
        Self { server, owner, lyre, inbox, keys, events, _keys_guard: keys_guard }
    }

    pub async fn members(&self, client: &Client, members: &[&UserId], encrypted: bool) {
        let _members = self.answer_members(members).await;
        self.enter(client, members, encrypted).await;
        client.get_room(the_room()).unwrap().sync_members().await.unwrap();
    }

    pub async fn answer_members(&self, members: &[&UserId]) -> MockGuard {
        let factory = EventFactory::new().room(the_room()).sender(owner_id());
        let list = members.iter().map(|id| factory.member(*id).membership(MembershipState::Join).into_raw()).collect();
        self.server.mock_get_members().ok(list).mount_as_scoped().await
    }

    pub async fn enter(&self, client: &Client, members: &[&UserId], encrypted: bool) {
        let factory = EventFactory::new().room(the_room()).sender(owner_id());
        let mut room = JoinedRoomBuilder::new(the_room());
        for id in members {
            room = room.add_state_event(factory.member(*id).membership(MembershipState::Join));
        }
        if encrypted {
            room = room.add_state_event(factory.room_encryption());
        } else {
            self.server.mock_room_state_encryption().expect_any_access_token().plain().mount().await;
        }
        self.server
            .mock_sync()
            .ok_and_run(client, |sync| {
                sync.add_joined_room(room);
            })
            .await;
    }

    pub async fn room(&self) {
        self.members(&self.owner, &[owner_id(), lyre_id()], true).await;
        self.members(&self.lyre, &[owner_id(), lyre_id()], true).await;
    }

    pub async fn unsigned_device(&self) -> Client {
        let laptop = device(&self.server, owner_id(), device_id!("LAPTOP"), false).await;
        self.server.exchange_e2ee_identities(&laptop, &self.lyre).await;
        self.server
            .mock_sync()
            .ok_and_run(&self.lyre, |sync| {
                sync.add_change_device(owner_id());
            })
            .await;
        self.members(&laptop, &[owner_id(), lyre_id()], true).await;
        laptop
    }

    pub async fn write(
        &self,
        from: &Client,
        content: impl MessageLikeEventContent,
        id: &EventId,
    ) -> Raw<AnySyncTimelineEvent> {
        let room: Room = from.get_room(the_room()).unwrap();
        let (sent, mock) = self.server.mock_room_send().ok_with_capture(id, from.user_id().unwrap());
        let _guard = mock.mock_once().mount_as_scoped().await;
        room.send(content).await.unwrap();
        sent.await.unwrap()
    }

    pub async fn deliver_keys(&self) {
        self.server.sync_back_pending_to_device_messages(Arc::clone(&self.keys), &self.lyre).await;
    }

    pub async fn receive(&mut self, events: Vec<Raw<AnySyncTimelineEvent>>) {
        let room = JoinedRoomBuilder::new(the_room()).add_timeline_bulk(events);
        let sync = self.server.mock_sync();
        let response = sync
            .ok_and_run_with_response(&self.lyre, |sync| {
                sync.add_joined_room(room);
            })
            .await;
        self.inbox.take(&response).await.unwrap();
    }

    pub async fn read_as_owner(&self, event: Raw<AnySyncTimelineEvent>) -> RoomMessageEventContent {
        self.server.sync_back_pending_to_device_messages(Arc::clone(&self.keys), &self.owner).await;
        let room = JoinedRoomBuilder::new(the_room()).add_timeline_event(event);
        let sync = self.server.mock_sync();
        let response = sync
            .ok_and_run_with_response(&self.owner, |sync| {
                sync.add_joined_room(room);
            })
            .await;
        let event = &response.rooms.joined[the_room()].timeline.events[0];
        event.raw().get_field("content").unwrap().unwrap()
    }

    pub async fn receive_nothing(&mut self) {
        let response = self.server.mock_sync().ok_and_run_with_response(&self.lyre, |_| {}).await;
        self.inbox.take(&response).await.unwrap();
    }

    pub async fn receive_invitation(&mut self, from: &UserId) {
        let factory = EventFactory::new().room(the_room()).sender(from);
        let room = InvitedRoomBuilder::new(the_room())
            .add_state_event(factory.member(lyre_id()).membership(MembershipState::Invite).into_raw::<_>());
        let sync = self.server.mock_sync();
        let response = sync
            .ok_and_run_with_response(&self.lyre, |sync| {
                sync.add_invited_room(room);
            })
            .await;
        self.inbox.take(&response).await.unwrap();
    }

    pub fn messages(&mut self) -> Vec<String> {
        self.replies().into_iter().map(|(text, _)| text).collect()
    }

    pub fn attachments(&mut self) -> Vec<(String, Vec<Attachment>)> {
        let mut found = Vec::new();
        while let Ok(event) = self.events.try_recv() {
            if let Event::Message { text, attachments, .. } = event {
                found.push((text, attachments));
            }
        }
        found
    }

    pub fn replies(&mut self) -> Vec<(String, Option<OwnedEventId>)> {
        let mut found = Vec::new();
        while let Ok(event) = self.events.try_recv() {
            if let Event::Message { text, sender, reply_to, .. } = event {
                assert_eq!(sender, owner_id());
                found.push((text, reply_to));
            }
        }
        found
    }

    pub fn ignored(&mut self) -> usize {
        let mut count = 0;
        while let Ok(event) = self.events.try_recv() {
            match event {
                Event::Note { text } if text.starts_with("ignored a message") => count += 1,
                event => panic!("unexpected: {event:?}"),
            }
        }
        count
    }

    pub async fn answers(&self) -> usize {
        tokio::time::sleep(Duration::from_millis(300)).await;
        self.requests("/send/").await
    }

    pub async fn bodies(&self, part: &str) -> Vec<String> {
        let requests = self.server.server().received_requests().await.unwrap();
        let matching = requests.iter().filter(|request| request.url.path().contains(part));
        matching.map(|request| String::from_utf8_lossy(&request.body).into_owned()).collect()
    }

    pub async fn requests(&self, part: &str) -> usize {
        self.bodies(part).await.len()
    }
}
