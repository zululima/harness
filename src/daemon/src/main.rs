mod client;
mod mcp;
mod paths;
mod server;
mod service;
mod session;
mod usage;

const HELP: &str = "harnessd, the background service of Harness

  harnessd serve              run the service (the default)
  harnessd install-service    start it now and at every login
  harnessd uninstall-service  stop it and no longer start it at login
  harnessd status             say whether it runs
  harnessd client             talk to the service from a script: JSON requests on stdin
  harnessd mcp-ask            the question tool, which Claude Code starts by itself
";

fn main() {
    let arg = std::env::args().nth(1).unwrap_or_else(|| "serve".into());
    let code = match arg.as_str() {
        "serve" => server::run(),
        "mcp-ask" => mcp::run(),
        "client" => client::run(),
        "install-service" => service::install(),
        "uninstall-service" => service::uninstall(),
        "status" => service::status(),
        "--version" | "-V" => {
            println!("harnessd {}", env!("CARGO_PKG_VERSION"));
            0
        }
        "--help" | "-h" => {
            print!("{HELP}");
            0
        }
        _ => {
            eprint!("{HELP}");
            2
        }
    };
    std::process::exit(code);
}
