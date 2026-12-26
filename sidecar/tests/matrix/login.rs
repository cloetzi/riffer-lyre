use std::time::Duration;

use lyre_matrix::{account, login, protocol::Event, sync::Sync};
use matrix_sdk::{
    Client,
    ruma::{EventId, MilliSecondsSinceUnixEpoch, device_id, event_id},
};
use matrix_sdk_test::JoinedRoomBuilder;

use crate::support::{World, allowed, device, lyre_id, owner_id, the_room, verification_request};
use tokio::sync::mpsc;

struct Login {
    lyre: Client,
    events: mpsc::UnboundedReceiver<Event>,
}

async fn quiet_homeserver(world: &World) {
    world.server.mock_room_send().ok(event_id!("$sent")).mount().await;
    world.server.mock_sync().with_delay(Duration::from_millis(50)).ok(|_| {}).with_priority(200).mount().await;
}

async fn while_signing_in(world: &World, test: impl AsyncFnOnce(Login)) {
    let (sender, mut events) = mpsc::unbounded_channel();
    let (_keep, commands) = mpsc::unbounded_channel();
    let allowed = allowed();
    let mut sync = Sync::new(world.lyre.clone(), sender.clone(), None);
    tokio::select! {
        ended = login::verify_all(&world.lyre, &allowed, &mut sync, commands, &sender) => panic!("{ended:?}"),
        () = async {
            assert_eq!(events.recv().await, Some(Event::VerificationNeeded { user: owner_id().to_owned() }));
            test(Login { lyre: world.lyre.clone(), events }).await;
        } => {}
    }
}

async fn request(world: &World, id: &EventId) {
    let event = verification_request().event_id(id).server_ts(MilliSecondsSinceUnixEpoch::now()).into_raw_sync();
    let room = JoinedRoomBuilder::new(the_room()).add_timeline_event(event);
    let sync = world.server.mock_sync().ok(|sync| {
        sync.add_joined_room(room);
    });
    sync.up_to_n_times(1).mount().await;
}

impl Login {
    async fn accepts(&self, id: &EventId) -> bool {
        for _ in 0..100 {
            let request = self.lyre.encryption().get_verification_request(owner_id(), id).await;
            if request.is_some_and(|request| request.is_ready()) {
                return true;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        false
    }

    async fn failure(&mut self) -> String {
        loop {
            if let Event::VerificationFailed { problem, .. } = self.events.recv().await.unwrap() {
                return problem;
            }
        }
    }
}

#[tokio::test]
async fn accepts_a_verification_after_two_that_got_in_each_others_way() {
    let world = World::unverified().await;
    world.room().await;
    quiet_homeserver(&world).await;
    while_signing_in(&world, async |mut login| {
        request(&world, event_id!("$abandoned")).await;
        assert!(login.accepts(event_id!("$abandoned")).await);
        request(&world, event_id!("$cancelled")).await;
        assert_eq!(login.failure().await, "cancelled: The user cancelled the verification");
        request(&world, event_id!("$new")).await;
        assert!(login.accepts(event_id!("$new")).await);
    })
    .await;
}

#[tokio::test]
async fn accepts_a_verification_after_one_that_was_abandoned_before_the_start() {
    let world = World::unverified().await;
    world.room().await;
    quiet_homeserver(&world).await;
    request(&world, event_id!("$abandoned")).await;
    while_signing_in(&world, async |login| {
        request(&world, event_id!("$new")).await;
        assert!(login.accepts(event_id!("$new")).await);
    })
    .await;
}

async fn password_for_a_new_identity(world: &World) {
    let refusal = world.server.mock_upload_cross_signing_keys().expect_any_access_token().uiaa_invalid_password();
    refusal.with_priority(1).up_to_n_times(1).mount().await;
}

#[tokio::test]
async fn makes_a_new_identity_for_an_account_that_has_one_elsewhere() {
    let world = World::new().await;
    let old = world.lyre.encryption().request_user_identity(lyre_id()).await.unwrap().unwrap();
    let restored = device(&world.server, lyre_id(), device_id!("RESTORED"), false).await;
    world.server.mock_sync().ok_and_run(&restored, |_| {}).await;
    password_for_a_new_identity(&world).await;
    account::create_identity(&restored, lyre_id(), "sesame", async || Ok(true)).await.unwrap();
    let new = restored.encryption().request_user_identity(lyre_id()).await.unwrap().unwrap();
    let own = restored.encryption().get_own_device().await.unwrap().unwrap();
    assert_ne!(new.master_key().get_first_key(), old.master_key().get_first_key());
    assert!(own.is_cross_signed_by_owner());
    assert_eq!(account::unverified(&restored, [&owner_id().to_owned()]).await.unwrap(), [owner_id()]);
    assert!(world.bodies("/keys/device_signing/upload").await.last().unwrap().contains("sesame"));
}

#[tokio::test]
async fn keeps_an_identity_elsewhere_when_the_owner_says_no() {
    let world = World::new().await;
    world.server.mock_logout().expect_any_access_token().ok().mount().await;
    let restored = device(&world.server, lyre_id(), device_id!("RESTORED"), false).await;
    let uploads = world.requests("/keys/device_signing/upload").await;
    let refused = account::create_identity(&restored, lyre_id(), "sesame", async || Ok(false)).await.unwrap_err();
    assert!(refused.to_string().starts_with("@lyre:example.org kept its encryption identity"), "{refused}");
    assert_eq!(world.requests("/keys/device_signing/upload").await, uploads);
    assert_eq!(world.requests("/logout").await, 1);
}
