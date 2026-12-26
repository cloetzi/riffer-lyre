use std::{process::exit, time::Duration};

use anyhow::{Context, Result};
use lyre_matrix::{
    login,
    protocol::{Event, Mode, Settings},
    serve,
};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader, stdin, stdout},
    sync::mpsc,
};

#[tokio::main(worker_threads = 2)]
async fn main() {
    let (events, mut written) = mpsc::unbounded_channel::<Event>();
    let writer = tokio::spawn(async move {
        let mut out = stdout();
        while let Some(event) = written.recv().await {
            let mut line = serde_json::to_vec(&event).expect("an event is always valid JSON");
            line.push(b'\n');
            if out.write_all(&line).await.is_err() || out.flush().await.is_err() {
                return;
            }
        }
    });

    let result = run(events.clone()).await;
    let code = i32::from(result.is_err());
    if let Err(error) = result {
        let _ = events.send(Event::Failed { problem: format!("{error:#}") });
    }
    drop(events);
    let _ = tokio::time::timeout(Duration::from_secs(1), writer).await;
    exit(code)
}

async fn run(events: mpsc::UnboundedSender<Event>) -> Result<()> {
    let mut lines = BufReader::new(stdin()).lines();
    let first = lines.next_line().await?.context("no settings arrived")?;
    let settings: Settings = serde_json::from_str(&first).context("the settings are not valid")?;

    let (sender, commands) = mpsc::unbounded_channel();
    let parent = async move {
        while let Some(line) = lines.next_line().await? {
            sender.send(serde_json::from_str(&line).context("a command is not valid")?)?;
        }
        Ok(())
    };

    tokio::select! {
        ended = parent => ended,
        ended = async {
            match settings.mode {
                Mode::Login => login::run(settings, commands, events).await,
                Mode::Serve => serve::run(settings, commands, events).await,
            }
        } => ended,
    }
}
