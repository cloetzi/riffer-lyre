use std::path::Path;

use anyhow::{Context, Result, anyhow, bail};
use matrix_sdk::{
    Client, ClientBuilder,
    authentication::matrix::MatrixSession,
    config::RequestConfig,
    encryption::CrossSigningResetAuthType,
    ruma::{OwnedUserId, UserId, api::client::uiaa},
};
use matrix_sdk_crypto::{CollectStrategy, DecryptionSettings, TrustRequirement};
use serde::{Deserialize, Serialize};
use std::time::Duration;

use crate::protocol::Settings;

const SESSION: &[u8] = b"lyre.session";
const DEVICE: &[u8] = b"lyre.device";
const REQUEST_TIMEOUT: Duration = Duration::from_secs(30);
const RETRY_TIME: Duration = Duration::from_secs(60);

pub fn trusting_signed_devices(builder: ClientBuilder) -> ClientBuilder {
    builder
        .with_room_key_recipient_strategy(CollectStrategy::IdentityBasedStrategy)
        .with_decryption_settings(DecryptionSettings { sender_device_trust_requirement: TrustRequirement::CrossSigned })
}

pub async fn open(settings: &Settings) -> Result<Client> {
    let requests = RequestConfig::new().timeout(REQUEST_TIMEOUT).max_retry_time(RETRY_TIME);
    let builder = Client::builder()
        .homeserver_url(&settings.homeserver)
        .request_config(requests)
        .sqlite_store(store(&settings.folder), Some(&settings.store_key));
    trusting_signed_devices(builder)
        .build()
        .await
        .context("the store of the Matrix account does not open; is the key the one it was made with?")
}

fn store(folder: &Path) -> std::path::PathBuf {
    folder.join("store")
}

pub async fn restore(client: &Client, settings: &Settings) -> Result<bool> {
    let Some(session) = read::<MatrixSession>(client, SESSION).await? else { return Ok(false) };
    let user = &session.meta.user_id;
    if *user != settings.user {
        bail!(
            "the state folder is signed in as {user}, not as {}; \
             move its runtime/matrix folder away to sign in to another account",
            settings.user
        );
    }
    client.state_store().remove_kv_data(matrix_sdk::store::StateStoreDataKey::SyncToken).await?;
    client.restore_session(session).await.context("the saved sign-in does not work")?;
    Ok(true)
}

pub async fn sign_in(
    client: &Client,
    settings: &Settings,
    password: &str,
    ask_for_new_identity: impl AsyncFnOnce() -> Result<bool>,
) -> Result<()> {
    client
        .matrix_auth()
        .login_username(&settings.user, password)
        .device_id(&device_id(client).await?)
        .initial_device_display_name("Lyre")
        .send()
        .await
        .context("signing in failed")?;
    let session = client.matrix_auth().session().context("signing in gave no session")?;
    if session.meta.user_id != settings.user {
        bail!("the homeserver signed in {}, not {}", session.meta.user_id, settings.user);
    }
    create_identity(client, &settings.user, password, ask_for_new_identity).await?;
    write(client, SESSION, &session).await
}

async fn device_id(client: &Client) -> Result<String> {
    if let Some(id) = read(client, DEVICE).await? {
        return Ok(id);
    }
    let id = matrix_sdk::ruma::DeviceId::new().to_string();
    write(client, DEVICE, &id).await?;
    Ok(id)
}

pub async fn create_identity(
    client: &Client,
    user: &UserId,
    password: &str,
    ask_for_new_identity: impl AsyncFnOnce() -> Result<bool>,
) -> Result<()> {
    let encryption = client.encryption();
    if let Err(error) = encryption.bootstrap_cross_signing_if_needed(None).await {
        let challenge =
            error.as_uiaa_response().ok_or_else(|| anyhow!("creating the encryption identity failed: {error}"))?;
        let mut answer = uiaa::Password::new(identifier(user), password.to_owned());
        answer.session = challenge.session.clone();
        encryption
            .bootstrap_cross_signing(Some(uiaa::AuthData::Password(answer)))
            .await
            .context("creating the encryption identity failed")?;
    }
    if encryption.cross_signing_status().await.is_some_and(|status| status.is_complete()) {
        return Ok(());
    }
    if ask_for_new_identity().await? {
        return replace_identity(client, user, password).await.context("making a new encryption identity failed");
    }
    let _ = client.matrix_auth().logout().await;
    bail!(
        "{user} kept its encryption identity, and this state folder has no keys for it; \
         restore the state folder it was made in, or use a new account and an empty runtime/matrix folder"
    )
}

async fn replace_identity(client: &Client, user: &UserId, password: &str) -> Result<()> {
    let Some(reset) = client.encryption().reset_cross_signing().await? else { return Ok(()) };
    match reset.auth_type() {
        CrossSigningResetAuthType::Uiaa(challenge) => {
            reset.auth(challenge.as_password_auth_data(identifier(user), password.to_owned())).await?;
            Ok(())
        }
        CrossSigningResetAuthType::OAuth(_) => bail!("the homeserver does not accept the password for it"),
    }
}

fn identifier(user: &UserId) -> uiaa::UserIdentifier {
    uiaa::UserIdentifier::Matrix(uiaa::MatrixUserIdentifier::new(user.to_string()))
}

pub async fn unverified(client: &Client, users: impl IntoIterator<Item = &OwnedUserId>) -> Result<Vec<OwnedUserId>> {
    let mut found = Vec::new();
    for user in users {
        let identity = client.encryption().request_user_identity(user).await?;
        if !identity.is_some_and(|identity| identity.is_verified()) {
            found.push(user.clone());
        }
    }
    Ok(found)
}

async fn read<T: for<'a> Deserialize<'a>>(client: &Client, key: &[u8]) -> Result<Option<T>> {
    let saved = client.state_store().get_custom_value(key).await.context("the Matrix store cannot be read")?;
    saved.map(|value| serde_json::from_slice(&value).context("the Matrix store is damaged")).transpose()
}

async fn write<T: Serialize>(client: &Client, key: &[u8], value: &T) -> Result<()> {
    client
        .state_store()
        .set_custom_value_no_read(key, serde_json::to_vec(value)?)
        .await
        .context("the Matrix store cannot be written")
}
