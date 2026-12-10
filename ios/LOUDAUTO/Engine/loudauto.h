// LOUDAUTO's engine (crates/loudauto-ios), linked into the app as libloudauto_ios.a.
#pragma once

#include <stdint.h>

/// Starts the engine on its own thread. `config_json` is engine::embedded::EmbeddedConfig as
/// JSON: socket, soloist_data_dir, soloist_log, device_name, session_file.
/// Returns 0 once started, 1 for a null or bad config, 2 if already started, 3 if its thread
/// couldn't start. The app then talks to it over `socket` (engine-ipc, protocol 2).
int32_t loudauto_engine_start(const char *config_json);

/// Tells the engine the app came back after a while in the background (iOS suspended it): its
/// Spotify session reconnects and Soloist's loop asks for fresh state. A no-op before
/// loudauto_engine_start.
void loudauto_engine_wake(void);
