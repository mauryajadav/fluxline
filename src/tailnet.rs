use serde::Serialize;
use serde_json::Value;
use std::{path::Path, sync::OnceLock, time::Duration};
use tokio::{process::Command, time::timeout};

#[derive(Serialize)]
pub struct CompanionLink {
    pub url: Option<String>,
    pub message: String,
    pub can_start: bool,
    pub peer_count: Option<usize>,
}

impl CompanionLink {
    fn unavailable(message: &str, can_start: bool) -> Self {
        Self {
            url: None,
            message: message.into(),
            can_start,
            peer_count: None,
        }
    }
}

fn executable() -> Option<&'static str> {
    static PATH: OnceLock<Option<&'static str>> = OnceLock::new();
    *PATH.get_or_init(|| {
        [
            "/opt/homebrew/bin/tailscale",
            "/usr/local/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        ]
        .into_iter()
        .find(|path| Path::new(path).is_file())
    })
}

async fn command(args: &[&str]) -> Result<std::process::Output, &'static str> {
    let executable = executable().ok_or("Tailscale is not installed on this Mac.")?;
    timeout(
        Duration::from_secs(8),
        Command::new(executable)
            .env("TAILSCALE_BE_CLI", "1")
            .args(args)
            .kill_on_drop(true)
            .stdin(std::process::Stdio::null())
            .output(),
    )
    .await
    .map_err(|_| "Tailscale did not respond. Check its connection on this Mac.")?
    .map_err(|_| "Fluxline could not run Tailscale on this Mac.")
}

async fn read(args: &[&str]) -> Result<Value, &'static str> {
    let output = command(args).await?;
    if !output.status.success() {
        return Err("Tailscale is unavailable. Check its connection on this Mac.");
    }
    serde_json::from_slice(&output.stdout).map_err(|_| "Tailscale returned an unreadable status.")
}

fn get_hostname(status: &Value) -> Option<&str> {
    let hostname = status["Self"]["DNSName"].as_str()?.trim_end_matches('.');
    (hostname.ends_with(".ts.net")
        && hostname
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'-')))
    .then_some(hostname)
}

fn route_status(hostname: &str, configuration: &Value, phone_port: u16) -> CompanionLink {
    let endpoint = format!("{hostname}:443");
    if configuration["AllowFunnel"][&endpoint] == true {
        return CompanionLink::unavailable(
            "Port 443 is configured for public Funnel access. Disable Funnel for that port before using Fluxline.",
            false,
        );
    }
    let handler = &configuration["Web"][&endpoint]["Handlers"]["/"];
    let target = format!("http://127.0.0.1:{phone_port}");
    if handler["Proxy"].as_str() == Some(&target) && configuration["TCP"]["443"]["HTTPS"] == true {
        return CompanionLink {
            url: Some(format!("https://{hostname}/")),
            message: "Private HTTPS link is ready.".into(),
            can_start: false,
            peer_count: None,
        };
    }
    if !handler.is_null()
        || (!configuration["TCP"]["443"].is_null() && configuration["TCP"]["443"]["HTTPS"] != true)
    {
        return CompanionLink::unavailable(
            "Port 443 is already used by another Tailscale service.",
            false,
        );
    }
    CompanionLink::unavailable(
        "Tailscale is connected. Start the private companion link.",
        true,
    )
}

pub async fn link(phone_port: u16, start: bool) -> CompanionLink {
    let status = match read(&["status", "--json"]).await {
        Ok(value) => value,
        Err(message) => return CompanionLink::unavailable(message, false),
    };
    if status["BackendState"] != "Running" || status["Self"]["Online"] != true {
        return CompanionLink::unavailable(
            "Connect Tailscale on this Mac, then check again.",
            false,
        );
    }
    let Some(hostname) = get_hostname(&status) else {
        return CompanionLink::unavailable(
            "Enable MagicDNS and HTTPS in your Tailscale DNS settings, then check again.",
            false,
        );
    };
    let configuration = match read(&["serve", "status", "--json"]).await {
        Ok(value) => value,
        Err(message) => return CompanionLink::unavailable(message, false),
    };
    let peer_count = status["Peer"].as_object().map_or(0, |peers| peers.len());
    let mut link = route_status(hostname, &configuration, phone_port);
    link.peer_count = Some(peer_count);
    if !start || !link.can_start {
        return link;
    }
    // This is a private Serve route to the companion only. The editor stays on its own loopback port.
    let target = format!("http://127.0.0.1:{phone_port}");
    let outcome = command(&["serve", "--bg", "--https=443", &target]).await;
    if let Ok(configuration) = read(&["serve", "status", "--json"]).await {
        let mut result = route_status(hostname, &configuration, phone_port);
        result.peer_count = Some(peer_count);
        if result.url.is_some() || !result.can_start {
            return result;
        }
    }
    let message = match outcome {
        Err(message) => message,
        Ok(_) if status["CertDomains"].as_array().is_none_or(Vec::is_empty) => {
            "Enable HTTPS in your Tailscale DNS settings, then retry."
        }
        Ok(_) => {
            "Tailscale could not start the link. Check Serve permissions on this Mac, then retry."
        }
    };
    CompanionLink::unavailable(message, true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn discovers_only_the_private_companion_route() {
        let host = "mac.my-tailnet.ts.net";
        let mut config = json!({
            "TCP": {"443": {"HTTPS": true}},
            "Web": {"mac.my-tailnet.ts.net:443": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:4318"}}}}
        });
        assert_eq!(
            route_status(host, &config, 4318).url.as_deref(),
            Some("https://mac.my-tailnet.ts.net/")
        );
        assert!(!route_status(host, &config, 4328).can_start);
        config["AllowFunnel"] = json!({"mac.my-tailnet.ts.net:443": true});
        assert!(route_status(host, &config, 4318).url.is_none());
        assert!(!route_status(host, &config, 4318).can_start);
        assert!(route_status(host, &json!({}), 4318).can_start);
    }
}
