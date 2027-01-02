use std::{io::ErrorKind::NotFound, path::Path, path::PathBuf, time::Duration};

use anyhow::{Context, Result};
use matrix_sdk::{
    Client, Error,
    media::{MediaFormat, MediaRequestParameters},
    ruma::{
        api::error::ErrorKind,
        events::room::{EncryptedFile, MediaSource},
    },
};
use tokio::{fs, time::timeout};

use crate::protocol::Refusal;

const SILENCE: Duration = Duration::from_secs(60);

#[derive(Debug)]
pub struct Refused {
    pub reason: Refusal,
    pub problem: String,
}

impl Refused {
    fn later(error: impl std::fmt::Display) -> Self {
        Self { reason: Refusal::Later, problem: error.to_string() }
    }

    fn gone(error: impl std::fmt::Display) -> Self {
        Self { reason: Refusal::Gone, problem: error.to_string() }
    }

    fn too_large() -> Self {
        Self { reason: Refusal::TooLarge, problem: "the attachment is too large".into() }
    }
}

pub struct Downloads {
    folder: PathBuf,
}

impl Downloads {
    pub async fn open(folder: &Path) -> Result<Self> {
        let folder = folder.join("attachments");
        match fs::remove_dir_all(&folder).await {
            Err(error) if error.kind() != NotFound => Err(error),
            _ => fs::create_dir(&folder).await,
        }
        .context("the folder for attachments cannot be made")?;
        Ok(Self { folder })
    }

    pub fn path(&self, request: u64) -> PathBuf {
        self.folder.join(request.to_string())
    }
}

pub async fn fetch(client: &Client, reference: &str, max_bytes: usize, path: &Path) -> Result<(), Refused> {
    let file: EncryptedFile = serde_json::from_str(reference).map_err(Refused::gone)?;
    let bytes = download(client, file, max_bytes).await?;
    let written = fs::write(path, bytes).await;
    if written.is_err() {
        let _ = fs::remove_file(path).await;
    }
    written.map_err(Refused::later)
}

async fn download(client: &Client, file: EncryptedFile, max_bytes: usize) -> Result<Vec<u8>, Refused> {
    let request = MediaRequestParameters { source: MediaSource::Encrypted(Box::new(file)), format: MediaFormat::File };
    let media = client.media();
    let mut download = media.get_media_content(&request, false);
    let mut progress = download.subscribe_to_recv_progress();
    let mut download = download.into_future();
    loop {
        let content = tokio::select! {
            content = &mut download => Some(content),
            moved = timeout(SILENCE, progress.next()) => {
                moved.map_err(|_| Refused::later("the homeserver stopped sending the attachment"))?;
                None
            }
        };
        let moved = progress.get();
        if moved.current.max(moved.total) > max_bytes {
            return Err(Refused::too_large());
        }
        if let Some(content) = content {
            return content.map_err(refused);
        }
    }
}

fn refused(error: Error) -> Refused {
    match error {
        Error::DecryptorError(_) | Error::Io(_) => Refused::gone(error),
        _ if matches!(error.client_api_error_kind(), Some(ErrorKind::NotFound)) => Refused::gone(error),
        _ => Refused::later(error),
    }
}
