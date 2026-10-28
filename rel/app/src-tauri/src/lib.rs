use std::fs::{self, File, OpenOptions};
use std::io;
use std::net::{SocketAddr, TcpStream};
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::str::FromStr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::thread;
use std::time::{Duration, Instant};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Manager, Wry};

#[cfg(target_os = "macos")]
use base64::{engine::general_purpose::STANDARD as BASE64_STANDARD, Engine as _};

const DEFAULT_PORT: u16 = 32124;
const TRAY_ID: &str = "jidoka-tray";
#[cfg(target_os = "macos")]
const KEYCHAIN_SERVICE: &str = "dev.jido.Jidoka";
#[cfg(target_os = "macos")]
const VAULT_KEYCHAIN_ACCOUNT: &str = "credential-vault-key-v1";
#[cfg(target_os = "macos")]
const DATABASE_KEYCHAIN_ACCOUNT: &str = "database-encryption-key-v1";
#[cfg(target_os = "macos")]
const KEY_BYTES: usize = 32;

pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _argv, _cwd| {
            open_jidoka(app);
        }))
        .setup(|app| {
            let handle = app.handle();
            let status_item = menu_item(handle, "status", "Jidoka is stopped", false);
            let open_item = menu_item(handle, "open", "Open Jidoka", false);
            let settings_item = menu_item(handle, "settings", "Settings…", false);
            let start_item = menu_item(handle, "start", "Start", true);
            let stop_item = menu_item(handle, "stop", "Stop", false);
            let restart_item = menu_item(handle, "restart", "Restart", false);
            let logs_item = menu_item(handle, "logs", "Open Log", true);
            let data_item = menu_item(handle, "data", "Open Data Folder", true);
            let quit_item = menu_item(handle, "quit", "Quit", true);

            let tray_menu = Menu::with_items(
                handle,
                &[
                    &status_item,
                    &PredefinedMenuItem::separator(handle)?,
                    &open_item,
                    &settings_item,
                    &PredefinedMenuItem::separator(handle)?,
                    &start_item,
                    &stop_item,
                    &restart_item,
                    &PredefinedMenuItem::separator(handle)?,
                    &logs_item,
                    &data_item,
                    &PredefinedMenuItem::separator(handle)?,
                    &quit_item,
                ],
            )?;

            let tray = TrayIconBuilder::with_id(TRAY_ID)
                .tooltip("Jidoka")
                .icon(handle.default_window_icon().unwrap().clone())
                .menu(&tray_menu)
                .show_menu_on_left_click(true)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "open" => open_jidoka(app),
                    "settings" => open_settings(app),
                    "start" => start_service(app),
                    "stop" => stop_service(app, false),
                    "restart" => stop_service(app, true),
                    "logs" => open_path(log_path()),
                    "data" => open_path(data_path()),
                    "quit" => quit(app),
                    _ => {}
                })
                .build(handle)?;

            app.manage(AppState {
                process: Mutex::new(None),
                status: Mutex::new(ServiceStatus::Stopped),
                restart_after_stop: AtomicBool::new(false),
                quitting: AtomicBool::new(false),
                open_when_ready: AtomicBool::new(true),
                status_item,
                open_item,
                settings_item,
                start_item,
                stop_item,
                restart_item,
                tray,
            });

            start_monitor(handle.clone());
            start_service(handle);
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("failed to build Jidoka Desktop");

    app.run(|app, event| match event {
        tauri::RunEvent::ExitRequested { .. } | tauri::RunEvent::Exit => {
            if let Some(state) = app.try_state::<AppState>() {
                terminate_process_group(&state, libc::SIGTERM);
            }
        }
        _ => {}
    });
}

struct AppState {
    process: Mutex<Option<Child>>,
    status: Mutex<ServiceStatus>,
    restart_after_stop: AtomicBool,
    quitting: AtomicBool,
    open_when_ready: AtomicBool,
    status_item: MenuItem<Wry>,
    open_item: MenuItem<Wry>,
    settings_item: MenuItem<Wry>,
    start_item: MenuItem<Wry>,
    stop_item: MenuItem<Wry>,
    restart_item: MenuItem<Wry>,
    tray: tauri::tray::TrayIcon<Wry>,
}

#[derive(Clone, Copy, PartialEq)]
enum ServiceStatus {
    Starting,
    Running,
    Stopping,
    Stopped,
    Failed,
}

fn start_service(app: &AppHandle) {
    let state = app.state::<AppState>();
    if state.quitting.load(Ordering::SeqCst) {
        return;
    }

    let mut process = state.process.lock().unwrap();
    if process.is_some() {
        return;
    }

    match service_command(app).and_then(|mut command| command.spawn()) {
        Ok(child) => {
            *process = Some(child);
            drop(process);
            set_status(&state, ServiceStatus::Starting);
        }
        Err(error) => {
            eprintln!("failed to start Jidoka: {error}");
            drop(process);
            set_status(&state, ServiceStatus::Failed);
        }
    }
}

fn stop_service(app: &AppHandle, restart: bool) {
    let state = app.state::<AppState>();
    state.restart_after_stop.store(restart, Ordering::SeqCst);

    if state.process.lock().unwrap().is_some() {
        set_status(&state, ServiceStatus::Stopping);
        terminate_process_group(&state, libc::SIGTERM);
    } else if restart {
        start_service(app);
    } else {
        set_status(&state, ServiceStatus::Stopped);
    }
}

fn start_monitor(app: AppHandle) {
    thread::spawn(move || loop {
        let state = app.state::<AppState>();
        let mut exited = None;

        {
            let mut process = state.process.lock().unwrap();
            if let Some(child) = process.as_mut() {
                match child.try_wait() {
                    Ok(Some(exit_status)) => {
                        exited = Some(exit_status.success());
                        *process = None;
                    }
                    Ok(None) => {}
                    Err(error) => {
                        eprintln!("failed to read Jidoka process state: {error}");
                        exited = Some(false);
                        *process = None;
                    }
                }
            }
        }

        if let Some(success) = exited {
            if state.quitting.load(Ordering::SeqCst) {
                break;
            }

            let restart = state.restart_after_stop.swap(false, Ordering::SeqCst);
            set_status(
                &state,
                if success || restart {
                    ServiceStatus::Stopped
                } else {
                    ServiceStatus::Failed
                },
            );

            if restart {
                start_service(&app);
            }
        } else if current_status(&state) == ServiceStatus::Starting && port_is_ready() {
            set_status(&state, ServiceStatus::Running);

            if state.open_when_ready.swap(false, Ordering::SeqCst) {
                open_jidoka(&app);
            }
        }

        thread::sleep(Duration::from_millis(250));
    });
}

fn quit(app: &AppHandle) {
    let state = app.state::<AppState>();
    state.quitting.store(true, Ordering::SeqCst);
    state.restart_after_stop.store(false, Ordering::SeqCst);
    set_status(&state, ServiceStatus::Stopping);
    terminate_process_group(&state, libc::SIGTERM);

    let app = app.clone();
    thread::spawn(move || {
        let deadline = Instant::now() + Duration::from_secs(10);

        while Instant::now() < deadline {
            let running = app.state::<AppState>().process.lock().unwrap().is_some();

            if !running {
                app.exit(0);
                return;
            }

            thread::sleep(Duration::from_millis(100));
        }

        terminate_process_group(&app.state::<AppState>(), libc::SIGKILL);
        app.exit(1);
    });
}

fn service_command(app: &AppHandle) -> io::Result<Command> {
    let mut command = if cfg!(debug_assertions) {
        let project_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../..");
        let mut command = Command::new("mix");
        command.arg("phx.server");
        command.current_dir(project_dir);
        command.env("MIX_ENV", "dev");
        command.env("MIX_TARGET", "desktop");
        command
    } else {
        let resource_dir = app
            .path()
            .resource_dir()
            .map_err(|error| io::Error::other(error.to_string()))?;
        Command::new(resource_dir.join("rel/bin/desktop"))
    };

    let log = open_log()?;
    configure_encryption_keys(&mut command, !cfg!(debug_assertions))?;

    command
        .env("JIDOKA_DESKTOP_PORT", desktop_port().to_string())
        .env("JIDOKA_PORT", desktop_port().to_string())
        .env("PORT", desktop_port().to_string())
        .stdin(Stdio::null())
        .stdout(Stdio::from(log.try_clone()?))
        .stderr(Stdio::from(log))
        .process_group(0);

    Ok(command)
}

#[cfg(target_os = "macos")]
fn configure_encryption_keys(command: &mut Command, database_encrypted: bool) -> io::Result<()> {
    if database_encrypted {
        command.env("JIDOKA_VAULT_KEY", macos_vault_key()?);
        command.env("JIDOKA_DATABASE_KEY_HEX", macos_database_key_hex()?);
    } else {
        command.env_remove("JIDOKA_VAULT_KEY");
        command.env_remove("JIDOKA_DATABASE_KEY_HEX");
    }

    Ok(())
}

#[cfg(not(target_os = "macos"))]
fn configure_encryption_keys(command: &mut Command, database_encrypted: bool) -> io::Result<()> {
    if !database_encrypted {
        command.env_remove("JIDOKA_VAULT_KEY");
        command.env_remove("JIDOKA_DATABASE_KEY_HEX");
    }

    Ok(())
}

#[cfg(target_os = "macos")]
fn macos_vault_key() -> io::Result<String> {
    macos_key(VAULT_KEYCHAIN_ACCOUNT, "vault")
}

#[cfg(target_os = "macos")]
fn macos_database_key_hex() -> io::Result<String> {
    key_hex(&macos_key(DATABASE_KEYCHAIN_ACCOUNT, "database")?)
}

#[cfg(target_os = "macos")]
fn macos_key(account: &str, label: &str) -> io::Result<String> {
    let store = apple_native_keyring_store::keychain::Store::new().map_err(keychain_error)?;
    keyring_core::set_default_store(store);

    let entry = keyring_core::Entry::new(KEYCHAIN_SERVICE, account).map_err(keychain_error)?;

    match entry.get_password() {
        Ok(encoded) => validate_key(encoded, label),
        Err(keyring_core::Error::NoEntry) => {
            let encoded = generate_key()?;
            entry.set_password(&encoded).map_err(keychain_error)?;
            validate_key(entry.get_password().map_err(keychain_error)?, label)
        }
        Err(error) => Err(keychain_error(error)),
    }
}

#[cfg(target_os = "macos")]
fn generate_key() -> io::Result<String> {
    let mut key = [0_u8; KEY_BYTES];
    getrandom::fill(&mut key).map_err(|error| io::Error::other(error.to_string()))?;
    Ok(BASE64_STANDARD.encode(key))
}

#[cfg(target_os = "macos")]
fn validate_key(encoded: String, label: &str) -> io::Result<String> {
    match BASE64_STANDARD.decode(&encoded) {
        Ok(key) if key.len() == KEY_BYTES => Ok(encoded),
        _ => Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("the Jidoka Keychain {label} key is invalid"),
        )),
    }
}

#[cfg(target_os = "macos")]
fn key_hex(encoded: &str) -> io::Result<String> {
    let key = BASE64_STANDARD
        .decode(encoded)
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid database key"))?;

    if key.len() != KEY_BYTES {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "invalid database key length",
        ));
    }

    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut result = String::with_capacity(KEY_BYTES * 2);

    for byte in key {
        result.push(HEX[(byte >> 4) as usize] as char);
        result.push(HEX[(byte & 0x0f) as usize] as char);
    }

    Ok(result)
}

#[cfg(target_os = "macos")]
fn keychain_error(error: keyring_core::Error) -> io::Error {
    io::Error::other(format!("Jidoka Keychain access failed: {error}"))
}

fn open_log() -> io::Result<File> {
    let path = log_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }

    OpenOptions::new().create(true).append(true).open(path)
}

fn set_status(state: &AppState, status: ServiceStatus) {
    *state.status.lock().unwrap() = status;

    let (label, open, start, stop, restart) = match status {
        ServiceStatus::Starting => ("Jidoka is starting…", false, false, true, true),
        ServiceStatus::Running => ("Jidoka is running", true, false, true, true),
        ServiceStatus::Stopping => ("Jidoka is stopping…", false, false, false, false),
        ServiceStatus::Stopped => ("Jidoka is stopped", false, true, false, false),
        ServiceStatus::Failed => ("Jidoka failed to start", false, true, false, false),
    };

    let _ = state.status_item.set_text(label);
    let _ = state.open_item.set_enabled(open);
    let _ = state.settings_item.set_enabled(open);
    let _ = state.start_item.set_enabled(start);
    let _ = state.stop_item.set_enabled(stop);
    let _ = state.restart_item.set_enabled(restart);
    let _ = state.tray.set_tooltip(Some(label));
}

fn current_status(state: &AppState) -> ServiceStatus {
    *state.status.lock().unwrap()
}

fn terminate_process_group(state: &AppState, signal: libc::c_int) {
    if let Some(child) = state.process.lock().unwrap().as_ref() {
        unsafe {
            libc::kill(-(child.id() as libc::pid_t), signal);
        }
    }
}

fn port_is_ready() -> bool {
    let address = SocketAddr::from_str(&format!("127.0.0.1:{}", desktop_port())).unwrap();
    TcpStream::connect_timeout(&address, Duration::from_millis(100)).is_ok()
}

fn desktop_port() -> u16 {
    std::env::var("JIDOKA_DESKTOP_PORT")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(DEFAULT_PORT)
}

fn open_jidoka(_app: &AppHandle) {
    open_path(format!("http://127.0.0.1:{}", desktop_port()));
}

fn open_settings(_app: &AppHandle) {
    open_path(format!("http://127.0.0.1:{}/settings", desktop_port()));
}

fn open_path(path: impl Into<PathBuf>) {
    let _ = Command::new("open").arg(path.into()).spawn();
}

fn log_path() -> PathBuf {
    home_dir().join("Library/Logs/Jidoka.log")
}

fn data_path() -> PathBuf {
    home_dir().join(".jido")
}

fn home_dir() -> PathBuf {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn menu_item(app: &AppHandle, id: &str, label: &str, enabled: bool) -> MenuItem<Wry> {
    MenuItem::with_id(app, id, label, enabled, None::<&str>).expect("failed to create menu item")
}

#[cfg(all(test, target_os = "macos"))]
mod tests {
    use super::*;

    #[test]
    fn generated_keys_are_valid_and_unique() {
        let first = generate_key().unwrap();
        let second = generate_key().unwrap();

        assert_ne!(first, second);
        assert_eq!(validate_key(first.clone(), "test").unwrap(), first);
        assert_eq!(validate_key(second.clone(), "test").unwrap(), second);
        assert_eq!(key_hex(&first).unwrap().len(), 64);
        assert_eq!(key_hex(&second).unwrap().len(), 64);
    }

    #[test]
    fn rejects_invalid_keys() {
        assert!(validate_key("not-base64".to_string(), "test").is_err());
        assert!(validate_key(BASE64_STANDARD.encode([0_u8; 31]), "test").is_err());
        assert!(key_hex("not-base64").is_err());
    }
}
