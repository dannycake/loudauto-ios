//! LOUDAUTO's engine as a static library for the iPhone app: one C function starts it, on
//! its own thread, and from then on the app talks to it over its socket like the desktop
//! window does (`engine-ipc`). A second one tells it the app came back from a suspension.

use std::ffi::{CStr, c_char};
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};

use engine::embedded::{EmbeddedConfig, Wake, run_embedded};

/// Set by the first start that got as far as starting: the engine runs once per process.
static STARTED: AtomicBool = AtomicBool::new(false);
/// How the app reaches the started engine's session; set by the first start.
static WAKE: OnceLock<Wake> = OnceLock::new();

/// Starts the engine. `config_json` is an `engine::embedded::EmbeddedConfig` as JSON (UTF-8,
/// NUL-terminated). Returns 0 once the engine's thread is running, 1 if `config_json` is null
/// or not such a config, 2 if the engine was already started, 3 if its thread couldn't start.
/// Logs go to stderr at `info`, unless `RUST_LOG` says otherwise.
///
/// # Safety
/// `config_json` is null or points to a NUL-terminated string that stays valid during the call.
#[unsafe(no_mangle)]
pub extern "C" fn loudauto_engine_start(config_json: *const c_char) -> i32 {
    let Some(cfg) = parse(config_json) else {
        return 1;
    };
    if STARTED.swap(true, Ordering::SeqCst) {
        return 2;
    }
    let wake = WAKE.get_or_init(Wake::default).clone();
    let _ = env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info"))
        .try_init();
    let spawned = std::thread::Builder::new()
        .name("loudauto-engine".into())
        .spawn(move || {
            let runtime = match tokio::runtime::Builder::new_multi_thread()
                .enable_all()
                .build()
            {
                Ok(runtime) => runtime,
                Err(e) => {
                    log::error!("loudauto engine: no async runtime: {e}");
                    return;
                }
            };
            if let Err(e) = runtime.block_on(run_embedded(cfg, wake)) {
                log::error!("loudauto engine: {e}");
            }
        });
    match spawned {
        Ok(_) => 0,
        Err(e) => {
            log::error!("loudauto engine: no thread: {e}");
            STARTED.store(false, Ordering::SeqCst);
            3
        }
    }
}

/// Tells the engine the app came back to the foreground after a while in the background, as
/// the desktop's resume from sleep does: its Spotify session reconnects (iOS's suspension left
/// the old one looking valid) and Soloist's loop asks for fresh state. A no-op before
/// `loudauto_engine_start`, or before the engine has got that far.
#[unsafe(no_mangle)]
pub extern "C" fn loudauto_engine_wake() {
    if let Some(wake) = WAKE.get()
        && wake.wake()
    {
        log::info!("loudauto engine: woken");
    }
}

fn parse(config_json: *const c_char) -> Option<EmbeddedConfig> {
    if config_json.is_null() {
        return None;
    }
    // SAFETY: non-null, and the caller promises a NUL-terminated string valid for the call.
    let text = unsafe { CStr::from_ptr(config_json) }.to_str().ok()?;
    serde_json::from_str(text).ok()
}

#[cfg(test)]
mod tests {
    use std::ffi::CString;
    use std::time::Duration;

    use engine_ipc::{EngineClient, Role};
    use tokio::time::{sleep, timeout};

    use super::*;

    fn json(value: serde_json::Value) -> CString {
        CString::new(value.to_string()).unwrap()
    }

    #[test]
    fn bad_json_is_1() {
        let not_config = json(serde_json::json!({ "socket": 3 }));
        assert_eq!(loudauto_engine_start(not_config.as_ptr()), 1);
        assert_eq!(loudauto_engine_start(std::ptr::null()), 1);
    }

    /// One test starts the engine: it can only start once per process.
    #[tokio::test]
    async fn starts_once_and_answers() {
        let dir = tempfile::tempdir().unwrap();
        let socket = dir.path().join("e.sock");
        let config = json(serde_json::json!({
            "socket": socket,
            "soloist_data_dir": dir.path().join("soloist-data"),
            "soloist_log": dir.path().join("soloist.log"),
            "device_name": "LOUDAUTO iPhone",
            "session_file": dir.path().join("spotify-session.json"),
        }));
        assert_eq!(loudauto_engine_start(config.as_ptr()), 0);
        assert_eq!(loudauto_engine_start(config.as_ptr()), 2);
        timeout(Duration::from_secs(5), async {
            while EngineClient::connect_at(&socket, Role::Window)
                .await
                .is_err()
            {
                sleep(Duration::from_millis(50)).await;
            }
        })
        .await
        .expect("the engine never answered on its socket");
        loudauto_engine_wake();
        assert_eq!(
            WAKE.get().and_then(Wake::wakes),
            Some(1),
            "the wake reached the engine"
        );
    }
}
