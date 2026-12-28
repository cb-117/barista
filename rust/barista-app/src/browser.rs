//! Ephemeral, read-only dashboard for Linux browsers. Never write a report to disk.
use barista_core::{
    new_id,
    usage::{report_template, Period},
};
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::process::{Command, Stdio};
use std::sync::{
    atomic::{AtomicU64, Ordering},
    Arc,
};
use std::time::{Duration, Instant};

#[derive(Debug, PartialEq)]
enum Route {
    Page,
    Data,
    Prompts,
}

// The launch path works once. Only the resulting document receives the independent
// request key. No cookies, CORS, preflights, query strings, request bodies or actions.
fn route(request: &str, host: &str, path: &str, key: &str, loaded: bool) -> Option<Route> {
    let mut lines = request.strip_suffix("\r\n\r\n")?.split("\r\n");
    let first = lines.next()?;
    let mut headers = std::collections::HashMap::new();
    for line in lines {
        let (k, v) = line.split_once(':')?;
        if k.is_empty() || !k.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') || v.contains(['\r', '\n', '\0']) {
            return None;
        }
        if headers.insert(k.to_ascii_lowercase(), v.trim()).is_some() {
            return None;
        }
    }
    let header = |k: &str| headers.get(k).copied();
    if header("host") != Some(host) || header("transfer-encoding").is_some() || header("content-length").is_some_and(|n| n != "0") {
        return None;
    }
    if !loaded
        && first == format!("GET /{path} HTTP/1.1")
        && header("origin").is_none()
        && header("sec-fetch-site").is_none_or(|v| v == "none")
        && header("sec-fetch-mode").is_none_or(|v| v == "navigate")
        && header("sec-fetch-dest").is_none_or(|v| v == "document")
    {
        return Some(Route::Page);
    }
    let answer = match first {
        "POST /data HTTP/1.1" => Route::Data,
        "POST /prompts HTTP/1.1" => Route::Prompts,
        _ => return None,
    };
    if loaded
        && header("origin") == Some(format!("http://{host}").as_str())
        && header("sec-fetch-site").is_none_or(|v| v == "same-origin")
        && header("x-barista") == Some(key)
    {
        return Some(answer);
    }
    None
}

fn page(nonce: &str, key: &str) -> String {
    // The standalone report app only calls receive() with locally generated data.
    // Use the embedded navigation controls, without binding any native commands.
    let shim = r#"
history.replaceState(null, "", "/");
let done = false;
const stop = () => {
  done = true;
  document.body.textContent = "Live report closed. Open the report from Barista to reconnect.";
};
const ask = (path, wait) => fetch(path, {
  method:"POST", mode:"same-origin", credentials:"omit", redirect:"error",
  cache:"no-store", referrerPolicy:"same-origin",
  headers:{"X-Barista":"__KEY__"}, signal:AbortSignal.timeout(wait)
});
async function fromPage(message) {
  // The page posts "ready" before this script's own variables exist.
  if (message.cmd !== "copy" && message.cmd !== "prompts") return;
  if (done) return;
  if (message.cmd === "copy") {
    navigator.clipboard?.writeText(message.text).then(() => window.barista.receive({type:"copied"}), () => {});
  } else {
    let reply = {type:"prompts", failed:true};
    try {
      const response = await ask("/prompts", 60000);
      if (response.ok) reply = await response.json();
    } catch {}
    if (!done) window.barista.receive(reply);
  }
}
async function updateReport() {
  if (done) return;
  try {
    // One connection is served at a time, so this also waits out a slow prompt search.
    const response = await ask("/data", 60000);
    if (!response.ok) return stop();
    if (response.status !== 204) window.barista.receive(await response.json());
    setTimeout(updateReport, response.status === 204 ? 1500 : 10000);
  } catch { stop(); }
}
window.addEventListener("pagehide", stop, {once:true});
updateReport();
"#
    .replace("__KEY__", key);
    let template = report_template()
        .lines()
        .filter(|line| !line.contains("http-equiv=\"Content-Security-Policy\""))
        .collect::<Vec<_>>()
        .join("\n");
    template
        .replace("<script>", &format!("<script nonce=\"{nonce}\">"))
        .replace(
            "const WIN_HOST = window.chrome && window.chrome.webview;",
            "const WIN_HOST = {postMessage(message) { fromPage(message); }, addEventListener() {}};",
        )
        .replace("</head>", "<style>#actions,.iconbtn{display:none!important}</style></head>")
        .replace("</script>", &format!("\n{shim}\n</script>"))
}

fn read(stream: &mut TcpStream) -> Option<String> {
    let deadline = Instant::now() + Duration::from_millis(750);
    let mut bytes = [0; 8192];
    let mut n = 0;
    while n < bytes.len() {
        stream
            .set_read_timeout(Some(deadline.checked_duration_since(Instant::now())?))
            .ok()?;
        let count = stream.read(&mut bytes[n..]).ok()?;
        if count == 0 {
            return None;
        }
        n += count;
        if bytes[..n].ends_with(b"\r\n\r\n") {
            return std::str::from_utf8(&bytes[..n]).ok().map(str::to_owned);
        }
    }
    None
}

fn send(stream: &mut TcpStream, status: &str, mime: &str, nonce: &str, body: &str) -> std::io::Result<()> {
    let headers=format!("HTTP/1.1 {status}\r\nContent-Type: {mime}; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\
        Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n\
        Cross-Origin-Resource-Policy: same-origin\r\nCross-Origin-Opener-Policy: same-origin\r\n\
        Content-Security-Policy: default-src 'none'; script-src 'nonce-{nonce}'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'\r\n\r\n",body.len());
    let deadline = Instant::now() + Duration::from_secs(3);
    for part in [&headers[..], body] {
        let mut rest = part.as_bytes();
        while !rest.is_empty() {
            stream.set_write_timeout(Some(deadline.saturating_duration_since(Instant::now())))?;
            let written = stream.write(rest)?;
            if written == 0 {
                return Err(std::io::ErrorKind::WriteZero.into());
            }
            rest = &rest[written..];
        }
    }
    Ok(())
}

static GENERATION: AtomicU64 = AtomicU64::new(0);

/// One browser session at a time. A new launch invalidates earlier links. The
/// worker has a weak reference so closing Barista never waits for a browser.
pub fn open(app: &crate::Shared, period: Period, private: bool) -> bool {
    let Ok(listener) = TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0)) else {
        return false;
    };
    let Ok(addr) = listener.local_addr() else { return false };
    if listener.set_nonblocking(true).is_err() {
        return false;
    }
    let host = addr.to_string();
    let path = new_id();
    let key = new_id();
    let nonce = new_id();
    let launcher = if cfg!(windows) {
        "explorer.exe"
    } else if cfg!(target_os = "macos") {
        "open"
    } else {
        "xdg-open"
    };
    let Ok(mut child) = Command::new(launcher)
        .arg(format!("http://{host}/{path}"))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    else {
        return false;
    };
    let generation = GENERATION.fetch_add(1, Ordering::AcqRel).wrapping_add(1);
    let weak = Arc::downgrade(app);
    std::thread::Builder::new()
        .name("usage-browser".into())
        .spawn(move || {
            let started = Instant::now();
            let mut last = started;
            let mut loaded = false;
            let mut remaining = 2048;
            let mut reaped = false;
            while generation == GENERATION.load(Ordering::Acquire)
                && weak.strong_count() > 0
                && remaining > 0
                && last.elapsed() < Duration::from_secs(90)
                && started.elapsed() < Duration::from_secs(3600)
            {
                if !reaped {
                    if let Ok(Some(exit)) = child.try_wait() {
                        reaped = true;
                        if !cfg!(windows) && !exit.success() {
                            break;
                        }
                    }
                }
                let (mut client, peer) = match listener.accept() {
                    Ok(pair) => pair,
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        std::thread::sleep(Duration::from_millis(100));
                        continue;
                    }
                    Err(_) => break,
                };
                remaining -= 1;
                if !peer.ip().is_loopback() {
                    continue;
                }
                let route = read(&mut client).and_then(|request| route(&request, &host, &path, &key, loaded));
                if generation != GENERATION.load(Ordering::Acquire) {
                    break;
                }
                match route {
                    Some(Route::Page) => {
                        loaded = true;
                        let _ = send(&mut client, "200 OK", "text/html", &nonce, &page(&nonce, &key));
                    }
                    Some(Route::Data) => {
                        let Some(app) = weak.upgrade() else { break };
                        crate::refresh_usage(&app, Duration::from_secs(60));
                        let report = {
                            let state = crate::lock(&app);
                            state
                                .usage
                                .as_ref()
                                .map(|usage| crate::desktop::browser_report(&state, usage, private))
                        };
                        if let Some(report) = report {
                            let body = serde_json::json!({"type":"data","report":report,"period":period.id()}).to_string();
                            if body.len() > 16 * 1024 * 1024 {
                                break;
                            }
                            let _ = send(&mut client, "200 OK", "application/json", &nonce, &body);
                        } else {
                            let _ = send(&mut client, "204 No Content", "application/json", &nonce, "");
                        }
                    }
                    Some(Route::Prompts) => {
                        let Some(app) = weak.upgrade() else { break };
                        let body = crate::desktop::prompts_message(&app, private).to_string();
                        let _ = send(&mut client, "200 OK", "application/json", &nonce, &body);
                    }
                    None => {
                        let _ = send(&mut client, "404 Not Found", "text/plain", &nonce, "");
                        continue;
                    }
                }
                last = Instant::now();
            }
        })
        .is_ok()
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn initial_link_is_single_use_and_never_cross_site() {
        let request = "GET /first HTTP/1.1\r\nHost: 127.0.0.1:1234\r\nSec-Fetch-Site: none\r\nSec-Fetch-Dest: document\r\n\r\n";
        let check = |message: &str, loaded| route(message, "127.0.0.1:1234", "first", "next", loaded);
        assert_eq!(check(request, false), Some(Route::Page));
        assert_eq!(check(request, true), None);
        for (from, to) in [
            ("first", "first?query"),
            ("none", "cross-site"),
            ("document", "iframe"),
            ("127.0.0.1", "localhost"),
            ("GET", "POST"),
        ] {
            assert_eq!(check(&request.replace(from, to), false), None);
        }
    }
    #[test]
    fn data_requires_post_exact_host_origin_and_private_header() {
        let request =
            "POST /data HTTP/1.1\r\nHost: 127.0.0.1:1234\r\nOrigin: http://127.0.0.1:1234\r\nX-Barista: next\r\nContent-Length: 0\r\n\r\n";
        let check = |message: &str| route(message, "127.0.0.1:1234", "first", "next", true);
        assert_eq!(check(request), Some(Route::Data));
        assert_eq!(check(&request.replace("/data", "/prompts")), Some(Route::Prompts));
        assert_eq!(check(&request.replace("/data", "/prompts").replace("next", "other")), None);
        for (from, to) in [
            ("POST", "GET"),
            ("/data", "/actions"),
            ("next", "other"),
            ("http://", "https://"),
            ("X-Barista", "Unknown"),
            ("Host:", "Host: 127.0.0.1:1234\r\nHost:"),
            ("Origin:", "Origin: null\r\nOrigin:"),
            ("Length: 0", "Length: 1"),
            ("Content-Length", "Transfer-Encoding"),
        ] {
            assert_eq!(check(&request.replace(from, to)), None);
        }
    }
    #[test]
    fn loopback_response_is_framed_non_cacheable_and_not_embeddable() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let addr = listener.local_addr().unwrap();
        let mut client = TcpStream::connect(addr).unwrap();
        let (mut server, _) = listener.accept().unwrap();
        let request = format!("GET /once HTTP/1.1\r\nHost: {addr}\r\n\r\n");
        client.write_all(request.as_bytes()).unwrap();
        assert_eq!(read(&mut server).unwrap(), request);
        send(&mut server, "200 OK", "text/html", "nonce1", "ok").unwrap();
        drop(server);
        let mut response = String::new();
        client.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        client.read_to_string(&mut response).unwrap();
        assert!(response.contains("Cache-Control: no-store"));
        assert!(response.contains("frame-ancestors 'none'"));
        assert!(response.contains("script-src 'nonce-nonce1'"));
        assert!(!response.contains("Access-Control-Allow-Origin"));
        assert!(response.ends_with("\r\n\r\nok"));
    }

    #[test]
    fn dashboard_uses_the_shared_live_template_without_embedded_usage() {
        let body = page("nonce1", "key2");
        assert!(body.contains("/*BARISTA_REPORT_DATA*/null"));
        assert!(body.contains("<script nonce=\"nonce1\">"));
        assert!(!body.contains("http-equiv=\"Content-Security-Policy\""));
        assert!(body.contains("X-Barista") && body.contains("key2") && body.contains("replaceState"));
    }
}
