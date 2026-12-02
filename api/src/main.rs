use std::sync::Arc;

use anyhow::Context;
use api::{app, auth::TokenKeys, config::Config, db, logging, state::AppState};

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let config = Config::from_env()?;
    logging::init(&config.log_level);
    let tokens = Arc::new(TokenKeys::from_secret(config.jwt_secret.as_bytes())?);

    let db = db::connect(&config.database_url).await?;
    db::migrate(&db).await?;

    let listener = tokio::net::TcpListener::bind(("0.0.0.0", config.port))
        .await
        .with_context(|| format!("failed to bind port {}", config.port))?;
    tracing::info!(message = "server.started", port = config.port);

    axum::serve(listener, app::router(AppState { db, tokens }))
        .with_graceful_shutdown(shutdown_signal())
        .await
        .context("server error")
}

async fn shutdown_signal() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    let terminate = async {
        if let Ok(mut signal) =
            tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
        {
            signal.recv().await;
        }
    };
    tokio::select! {
        () = ctrl_c => {},
        () = terminate => {},
    }
    tracing::info!(message = "server.stopping");
}
