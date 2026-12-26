use std::time::Duration;

use anyhow::{Result, anyhow};
use matrix_sdk::{
    Client,
    config::{SyncSettings, SyncToken},
    ruma::{
        api::{client::filter::FilterDefinition, error::ErrorKind},
        uint,
    },
    sync::SyncResponse,
};

use crate::protocol::{Event, Events};

const FIRST_PAUSE: Duration = Duration::from_secs(1);
const LONGEST_PAUSE: Duration = Duration::from_secs(60);

pub struct Sync {
    client: Client,
    events: Events,
    position: Option<String>,
    pause: Option<Duration>,
}

impl Sync {
    pub fn new(client: Client, events: Events, position: Option<String>) -> Self {
        Self { client, events, position, pause: None }
    }

    pub async fn next(&mut self, wait: Duration) -> Result<SyncResponse> {
        loop {
            match self.client.sync_once(self.settings(wait)).await {
                Ok(response) => {
                    self.position = Some(response.next_batch.clone());
                    if self.pause.take().is_some() {
                        self.note("the homeserver answers again".into());
                    }
                    return Ok(response);
                }
                Err(error) if signed_out(&error) => {
                    return Err(anyhow!("the homeserver signed Lyre out: {error}"));
                }
                Err(error) => self.rest(&error).await,
            }
        }
    }

    fn settings(&self, wait: Duration) -> SyncSettings {
        let mut filter = FilterDefinition::default();
        filter.room.timeline.limit = Some(uint!(100));
        let token = self.position.clone().map_or(SyncToken::NoToken, SyncToken::Specific);
        SyncSettings::default().timeout(wait).filter(filter.into()).token(token)
    }

    async fn rest(&mut self, error: &matrix_sdk::Error) {
        if self.pause.is_none() {
            self.note(format!("the homeserver does not answer, Lyre keeps trying: {error}"));
        }
        let pause = self.pause.map_or(FIRST_PAUSE, |last| (last * 2).min(LONGEST_PAUSE));
        self.pause = Some(pause);
        tokio::time::sleep(pause).await;
    }

    fn note(&self, text: String) {
        let _ = self.events.send(Event::Note { text });
    }
}

fn signed_out(error: &matrix_sdk::Error) -> bool {
    matches!(error.client_api_error_kind(), Some(ErrorKind::UnknownToken(_) | ErrorKind::UserDeactivated))
}
