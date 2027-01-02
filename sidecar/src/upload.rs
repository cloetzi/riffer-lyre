use std::io::Cursor;

use anyhow::{Context, Result};
use matrix_sdk::{
    Client, Error,
    media::MediaError,
    ruma::{
        UInt,
        events::room::{
            EncryptedFile, ImageInfo,
            message::{
                FileInfo, FileMessageEventContent, FormattedBody, ImageMessageEventContent, MessageType,
                RoomMessageEventContent,
            },
        },
    },
};
use tokio::fs;

use crate::{markdown, protocol::Upload};

pub enum Uploaded {
    Content(Box<RoomMessageEventContent>),
    TooLarge(String),
}

pub async fn upload(client: &Client, file: Upload) -> Result<Uploaded> {
    let bytes = fs::read(&file.path).await.context("the file cannot be read")?;
    let encrypted = match client.upload_encrypted_file(&mut Cursor::new(&bytes)).await {
        Ok(encrypted) => encrypted,
        Err(error) if too_large(&error) => return Ok(Uploaded::TooLarge(error.to_string())),
        Err(error) => return Err(error.into()),
    };
    Ok(Uploaded::Content(Box::new(RoomMessageEventContent::new(message(file, &bytes, encrypted)))))
}

fn too_large(error: &Error) -> bool {
    matches!(error, Error::Media(MediaError::MediaTooLargeToUpload { .. }))
        || error.as_client_api_error().is_some_and(|error| error.status_code == 413)
}

fn message(file: Upload, bytes: &[u8], encrypted: EncryptedFile) -> MessageType {
    let Upload { filename, caption, .. } = file;
    let formatted = caption.as_deref().map(|text| FormattedBody::html(markdown::to_html(text)));
    let body = caption.unwrap_or_else(|| filename.clone());
    let size = UInt::try_from(bytes.len()).ok();
    if let Some(media_type) = image_type(bytes) {
        let mut info = ImageInfo::new();
        info.mimetype = Some(media_type.into());
        info.size = size;
        let mut image = ImageMessageEventContent::encrypted(body, encrypted).info(Box::new(info));
        image.filename = Some(filename);
        image.formatted = formatted;
        MessageType::Image(image)
    } else {
        let mut info = FileInfo::new();
        info.size = size;
        let mut sent = FileMessageEventContent::encrypted(body, encrypted).info(Box::new(info));
        sent.filename = Some(filename);
        sent.formatted = formatted;
        MessageType::File(sent)
    }
}

fn image_type(bytes: &[u8]) -> Option<&'static str> {
    match bytes {
        [0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1a, b'\n', ..] => Some("image/png"),
        [0xff, 0xd8, 0xff, ..] => Some("image/jpeg"),
        [b'G', b'I', b'F', b'8', b'7' | b'9', b'a', ..] => Some("image/gif"),
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'E', b'B', b'P', ..] => Some("image/webp"),
        _ => None,
    }
}
