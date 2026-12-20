use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use std::{env, thread};

pub const LABEL: &str = "io.github.zululima.harness.daemon";
pub const DEFAULT_PORT: u16 = 47615;

pub fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").expect("HOME is not set"))
}

pub fn data_dir() -> PathBuf {
    if let Ok(dir) = env::var("HARNESS_DATA_DIR") {
        return PathBuf::from(dir);
    }
    if cfg!(target_os = "macos") {
        home().join("Library/Application Support/harness")
    } else if let Ok(dir) = env::var("XDG_DATA_HOME") {
        PathBuf::from(dir).join("harness")
    } else {
        home().join(".local/share/harness")
    }
}

pub fn now_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

pub fn random_hex(bytes: usize) -> String {
    let mut buf = vec![0u8; bytes];
    File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut buf)).expect("cannot read /dev/urandom");
    buf.iter().map(|b| format!("{b:02x}")).collect()
}

/// Writes a file only its owner can read, as the token and the port file must be.
pub fn write_private(path: &Path, contents: &str) -> io::Result<()> {
    let tmp = path.with_extension("tmp");
    let mut file = OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&tmp)?;
    file.write_all(contents.as_bytes())?;
    fs::rename(tmp, path)
}

/// The PATH a new terminal has. A service started at login gets a bare one, and Claude Code and
/// the hooks it runs need the user's tools.
pub fn login_path() -> String {
    let fallback = env::var("PATH").unwrap_or_else(|_| "/usr/local/bin:/usr/bin:/bin".into());
    let default_shell = if cfg!(target_os = "macos") { "/bin/zsh" } else { "/bin/bash" };
    let shell = env::var("SHELL").unwrap_or_else(|_| default_shell.into());
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || {
        let out = Command::new(shell)
            .args(["-lic", "printf '\\n__HARNESS_PATH__%s\\n' \"$PATH\""])
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output();
        let _ = tx.send(out);
    });
    let Ok(Ok(out)) = rx.recv_timeout(Duration::from_secs(10)) else { return fallback };
    String::from_utf8_lossy(&out.stdout)
        .lines()
        .find_map(|line| line.strip_prefix("__HARNESS_PATH__"))
        .filter(|path| !path.is_empty())
        .map(str::to_string)
        .unwrap_or(fallback)
}

pub fn find_claude(path: &str) -> PathBuf {
    if let Ok(exe) = env::var("HARNESS_CLAUDE") {
        return PathBuf::from(exe);
    }
    path.split(':')
        .map(|dir| Path::new(dir).join("claude"))
        .find(|exe| exe.is_file())
        .unwrap_or_else(|| home().join(".local/bin/claude"))
}

pub fn expand(path: &str) -> PathBuf {
    match path.strip_prefix("~") {
        Some(rest) => home().join(rest.trim_start_matches('/')),
        None => PathBuf::from(path),
    }
}
