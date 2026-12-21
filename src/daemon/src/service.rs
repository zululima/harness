use crate::mcp::http;
use crate::paths::{self, LABEL};
use std::os::unix::fs::MetadataExt;
use std::path::PathBuf;
use std::process::Command;
use std::{env, fs};

fn run(program: &str, args: &[&str]) -> bool {
    Command::new(program).args(args).status().map(|s| s.success()).unwrap_or(false)
}

fn uid() -> u32 {
    fs::metadata(paths::home()).map(|m| m.uid()).unwrap_or(501)
}

fn unit_file() -> PathBuf {
    if cfg!(target_os = "macos") {
        paths::home().join(format!("Library/LaunchAgents/{LABEL}.plist"))
    } else {
        paths::home().join(".config/systemd/user/harness.service")
    }
}

pub fn install() -> i32 {
    let exe = match env::current_exe().and_then(fs::canonicalize) {
        Ok(exe) => exe.to_string_lossy().into_owned(),
        Err(error) => {
            eprintln!("harnessd: {error}");
            return 1;
        }
    };
    let data = paths::data_dir();
    let file = unit_file();
    if fs::create_dir_all(&data).is_err() || fs::create_dir_all(file.parent().unwrap()).is_err() {
        eprintln!("harnessd: cannot create {}", data.display());
        return 1;
    }
    let ok = if cfg!(target_os = "macos") {
        let escape = |s: &str| s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
        let log = escape(&data.join("harnessd.log").to_string_lossy());
        let plist = format!(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>{LABEL}</string>
	<key>ProgramArguments</key>
	<array>
		<string>{}</string>
		<string>serve</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>StandardOutPath</key>
	<string>{log}</string>
	<key>StandardErrorPath</key>
	<string>{log}</string>
</dict>
</plist>
"#,
            escape(&exe)
        );
        let domain = format!("gui/{}", uid());
        let target = format!("{domain}/{LABEL}");
        let _ = Command::new("launchctl").args(["bootout", &target]).output();
        // bootout returns while the old service is still stopping, and bootstrap fails until it is gone.
        for _ in 0..300 {
            let listed = Command::new("launchctl").args(["print", &target]).output();
            if !listed.map(|o| o.status.success()).unwrap_or(false) {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
        fs::write(&file, plist).is_ok() && run("launchctl", &["bootstrap", &domain, &file.to_string_lossy()])
    } else {
        let unit = format!(
            "[Unit]\nDescription=Harness, the background service that runs Claude Code sessions\n\n[Service]\nExecStart=\"{exe}\" serve\nRestart=on-failure\n\n[Install]\nWantedBy=default.target\n"
        );
        fs::write(&file, unit).is_ok()
            && run("systemctl", &["--user", "daemon-reload"])
            && run("systemctl", &["--user", "enable", "--now", "harness.service"])
            && run("systemctl", &["--user", "restart", "harness.service"])
    };
    if ok {
        println!("The Harness service runs now and starts at every login ({}).", file.display());
        0
    } else {
        eprintln!("harnessd: could not start the service from {}", file.display());
        1
    }
}

pub fn uninstall() -> i32 {
    let file = unit_file();
    if cfg!(target_os = "macos") {
        let _ = Command::new("launchctl").args(["bootout", &format!("gui/{}/{LABEL}", uid())]).output();
    } else {
        run("systemctl", &["--user", "disable", "--now", "harness.service"]);
    }
    let _ = fs::remove_file(&file);
    println!("The Harness service is stopped and no longer starts at login. Chats stay in {}.", paths::data_dir().display());
    0
}

pub fn status() -> i32 {
    let installed = if unit_file().exists() { "starts at login" } else { "does not start at login" };
    match http("GET", "/health", None) {
        Ok((200, body)) => {
            println!("running, {installed}: {body}");
            0
        }
        Ok((code, _)) => {
            println!("something else answers on the port (HTTP {code}), {installed}");
            1
        }
        Err(error) => {
            println!("not running, {installed}: {error}");
            1
        }
    }
}
