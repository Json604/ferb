//! A stand-in daemon for the audit's A4 probe (`exec_peer_probe`): FERB's RPC server with the Mac's peer lookup and
//! FERB.app check put in place exactly as the daemon does (`ferb_platform_macos::rpc::attach`), and one FERB.app-only
//! read (`screen_use.status`) answering `{}`. It runs from a checkout's build folder, so its check is the checkout's
//! (FERB.app's identifier), and its data folder and socket are the temporary folder it is given. Never shipped: an
//! example is built only by `cargo build --examples`.
//!
//! Usage: `app_check_server <temporary folder> [seconds]`: serves `<folder>/run/ferb.sock` for that long (60 s).

#[cfg(target_os = "macos")]
#[tokio::main]
async fn main() {
    use std::path::PathBuf;
    use std::sync::Arc;

    use ferb_rpc::auth::{RunTokens, SystemClock};
    use ferb_rpc::wire::Params;
    use ferb_rpc::{Server, Session};

    let mut args = std::env::args().skip(1);
    let home = PathBuf::from(args.next().expect("a temporary folder"));
    let seconds: u64 = args.next().and_then(|s| s.parse().ok()).unwrap_or(60);
    let server = Server::new(
        home.join("run/ferb.sock"),
        Arc::new(RunTokens::new(Arc::new(SystemClock::default()))),
    );
    ferb_platform_macos::rpc::attach(&server, &home);
    server.register_unary("screen_use.status", |_s: Session, _p: Params| async {
        Ok(Params::new())
    });
    server.start().await.expect("the socket");
    println!("serving {}", server.path().display());
    tokio::time::sleep(std::time::Duration::from_secs(seconds)).await;
    server.close().await;
}

#[cfg(not(target_os = "macos"))]
fn main() {}
