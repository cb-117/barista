//! A stdio MCP server. The shared Barista app owns power requests, not this subprocess.
use crate::connection::AgentConnection;
use crate::models::*;
use crate::usage;
use serde_json::{json, Map, Value};
use std::collections::{HashSet, VecDeque};
use std::io::{BufRead, Read, Write};
use std::sync::LazyLock;
pub mod config;
pub mod insights;

static CATALOG: LazyLock<Value> =
    LazyLock::new(|| serde_json::from_str(include_str!(concat!(env!("OUT_DIR"), "/mcp.json"))).expect("MCP catalog"));
const MAX_BYTES: usize = 65536;

#[derive(Default)]
struct Client {
    initialized: bool,
    owned: HashSet<String>,
    released: VecDeque<String>,
    snapshot: Option<(std::time::Instant, Value)>,
}

pub fn permissions() -> Value {
    let keys = ["system", "usage", "prompts", "sessionControl"];
    match std::fs::read(usage::data_dir().join("mcp-permissions.json")) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => json!({"system":true,"usage":true,"prompts":false,"sessionControl":true}),
        bytes => bytes
            .ok()
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            .filter(|v| keys.iter().all(|k| v[*k].is_boolean()))
            .map(|v| Value::Object(keys.into_iter().map(|k| (k.to_string(), v[k].clone())).collect()))
            .unwrap_or_else(|| json!({"system":false,"usage":false,"prompts":false,"sessionControl":false})),
    }
}

const VERSIONS: [&str; 4] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

struct RpcError {
    code: i64,
    message: String,
}

fn rpc(code: i64, message: impl Into<String>) -> RpcError {
    RpcError {
        code,
        message: message.into(),
    }
}

pub struct McpServer {
    pub connection: AgentConnection,
}

impl McpServer {
    pub fn run(&self) {
        let stdin = std::io::stdin();
        let mut client = Client::default();
        let mut reader = stdin.lock();
        let mut line = Vec::new();
        loop {
            line.clear();
            match (&mut reader).take(1048578).read_until(b'\n', &mut line) {
                Ok(0) | Err(_) => break,
                Ok(_) => {}
            }
            if line.len() > 1048576 && !line.ends_with(b"\n") {
                let _ = reader.skip_until(b'\n');
            }
            while matches!(line.last(), Some(b'\n') | Some(b'\r')) {
                line.pop();
            }
            let mut response_id = Value::Null;
            match self.process(&line, &mut client, &mut response_id) {
                Ok(Some(result)) => emit(json!({"jsonrpc": "2.0", "id": response_id, "result": result})),
                Ok(None) => {}
                Err(error) => emit(json!({"jsonrpc": "2.0", "id": response_id, "error": {"code": error.code, "message": error.message}})),
            }
        }
    }

    fn process(&self, line: &[u8], client: &mut Client, response_id: &mut Value) -> std::result::Result<Option<Value>, RpcError> {
        if line.len() > 1_048_576 {
            return Err(rpc(-32700, "Expected a JSON message under 1 MiB."));
        }
        let decoded: Value = serde_json::from_slice(line).map_err(|_| rpc(-32700, "Invalid JSON."))?;
        let Value::Object(request) = decoded else {
            return Err(rpc(-32600, "Expected a JSON-RPC request object."));
        };
        if let Some(id) = request.get("id") {
            if !(id.as_str().is_some_and(|s| s.len() <= 1024) || id.is_number()) {
                return Err(rpc(-32600, "Request ID must be a string or number."));
            }
            *response_id = id.clone();
        }
        let method = match (
            request.get("jsonrpc").and_then(Value::as_str),
            request.get("method").and_then(Value::as_str),
        ) {
            (Some("2.0"), Some(method)) => method,
            _ => return Err(rpc(-32600, "Expected a JSON-RPC 2.0 request.")),
        };
        // Notifications never produce replies (including initialized/cancelled).
        if !request.contains_key("id") {
            return Ok(None);
        }
        let params = match request.get("params") {
            None => Map::new(),
            Some(Value::Object(params)) => params.clone(),
            Some(_) => return Err(rpc(-32602, "params must be an object.")),
        };
        let result = match method {
            "initialize" => {
                let Some(requested) = params.get("protocolVersion").and_then(Value::as_str) else {
                    return Err(rpc(-32602, "protocolVersion is required."));
                };
                if client.initialized {
                    return Err(rpc(-32602, "Already initialized."));
                }
                client.initialized = true;
                json!({
                    "protocolVersion": if VERSIONS.contains(&requested) { requested } else { VERSIONS[0] },
                    "capabilities": {"tools": {"listChanged": false},"resources":{"listChanged":false,"subscribe":false}},
                    "serverInfo": {"name": "barista", "title": "Barista", "version": VERSION},
                    "instructions": "Keep this computer awake only during active work. Acquire a named session, renew it with heartbeats (default TTL: 300 seconds), report progress, and release your own ID when done or waiting for the user. Sessions stop on expiry, process exit, battery protection, or the user's Stop action. Never reacquire to override a user's Stop. Display stays off-friendly by default. No lid-closed sleep override."
                })
            }
            "ping" => json!({}),

            _ if !client.initialized => return Err(rpc(-32000, "Initialize first.")),
            _ => self.dispatch(method, &params, client)?,
        };
        Ok(Some(result))
    }

    fn dispatch(&self, method: &str, params: &Map<String, Value>, client: &mut Client) -> std::result::Result<Value, RpcError> {
        if params.contains_key("cursor") {
            return Err(rpc(-32602, "Invalid cursor."));
        }
        let policy = permissions();
        let tools = rows(&CATALOG["tools"]);
        let available: Vec<_> = tools
            .iter()
            .filter(|t| rows(&t["access"]).iter().all(|a| policy[a.as_str().unwrap()] == true))
            .collect();
        let resource = method == "resources/read";
        match method {
            "tools/list" => return Ok(json!({"tools":available.iter().map(|t|metadata(t)).collect::<Vec<_>>()})),
            "resources/list" => {
                return Ok(
                    json!({"resources":available.iter().filter(|t|t["resource"]==true).map(|t|json!({"uri":uri(t),"name":name(t),"mimeType":"application/json"})).collect::<Vec<_>>()}),
                )
            }
            "resources/templates/list" => return Ok(json!({"resourceTemplates":[]})),
            "tools/call" | "resources/read" => {}
            _ => return Err(rpc(-32601, "Unsupported method.")),
        }
        let tool = tools
            .iter()
            .find(|t| {
                if resource {
                    t["resource"] == true && params.get("uri").and_then(Value::as_str) == Some(uri(t).as_str())
                } else {
                    params.get("name").and_then(Value::as_str) == Some(name(t).as_str())
                }
            })
            .ok_or_else(|| rpc(if resource { -32002 } else { -32602 }, "Unknown tool or resource."))?;
        let full = name(tool);
        let args = params.get("arguments").cloned().unwrap_or_else(|| json!({}));
        let schema = metadata(tool);
        let properties = &schema["inputSchema"]["properties"];
        if !args.is_object()
            || (resource && params.contains_key("arguments"))
            || !args.as_object().unwrap().keys().all(|k| properties.get(k).is_some())
            || !rows(&tool["required"]).iter().all(|k| args.get(k.as_str().unwrap()).is_some())
        {
            audit(&full, "invalid");
            return Err(rpc(-32602, "Unexpected or missing arguments."));
        }
        let result = (|| -> std::result::Result<Value, &'static str> {
            if !available.contains(&tool) {
                return Err("permission_denied");
            }
            if args.as_object().unwrap().iter().any(|(k, v)| !valid(&properties[k], v)) {
                return Err("invalid_argument");
            }
            let state = self
                .connection
                .send(&ControlRequest::new(ControlAction::Status))
                .ok()
                .filter(|r| r.ok)
                .and_then(|r| r.state)
                .ok_or("unavailable")?;
            let mut output = match tool["name"].as_str().unwrap() {
                "doctor" | "capabilities" => {
                    json!({"version":state.version,"connected":true,"permissions":policy,"maxResponseBytes":MAX_BYTES,"tools":available.iter().map(|t|name(t)).collect::<Vec<_>>()})
                }
                "status" | "sessions" | "history" | "activity" => client.sessions(&full, &state),
                "acquire" | "heartbeat" | "extend" | "release" => self.control(client, &full, &args, &state)?,
                other => client.insights(other, &args, &state)?,
            };
            if let Some(key) = tool["list"].as_str() {
                page(&mut output, key, &args)?
            }
            let text = output.to_string();
            if text.len() > 50000 {
                return Err("too_large");
            }
            if resource {
                return Ok(json!({"contents":[{"uri":uri(tool),"mimeType":"application/json","text":text}]}));
            }
            Ok(
                json!({"isError":false,"structuredContent":output,"content":[{"type":"text","text":if text.len()<4096{text}else{format!("See structuredContent for {full}.")}}]}),
            )
        })();
        audit(&full, result.as_ref().err().copied().unwrap_or("ok"));
        match result {
            Ok(value) => Ok(value),
            Err(code) if resource => Err(rpc(-32002, code)),
            Err(code) => Ok(
                json!({"isError":true,"structuredContent":{"error":{"code":code,"message":code.replace('_'," ")}},"content":[{"type":"text","text":code.replace('_'," ")}]}),
            ),
        }
    }

    fn control(&self, client: &mut Client, name: &str, args: &Value, state: &SessionSnapshot) -> std::result::Result<Value, &'static str> {
        let id = args["id"].as_str().unwrap_or_default();
        if name != "barista_acquire" && !client.owned.contains(id) {
            if name == "barista_release" && client.released.iter().any(|s| s == id) {
                return Ok(json!({"ok":true}));
            }
            return Err("not_owner");
        }
        let ttl = Some(args["ttl_seconds"].as_f64().unwrap_or(300.0));
        let request = match name {
            "barista_acquire" => {
                client.owned.retain(|id| state.sessions.iter().any(|s| s.id == *id));
                ControlRequest {
                    title: args["title"].as_str().map(str::to_owned),
                    seconds: ttl,
                    display: Some(args["display_awake"].as_bool().unwrap_or(false)),
                    process_id: args["pid"].as_f64().map(|n| n as i32),
                    max_seconds: Some(args["max_awake_seconds"].as_f64().unwrap_or(28800.0)),
                    stop_token: state.stop_token.clone(),
                    ..ControlRequest::new(ControlAction::Acquire)
                }
            }
            "barista_heartbeat" => ControlRequest {
                seconds: ttl,
                progress: args["progress"].as_f64(),
                message: args["message"].as_str().map(str::to_owned),
                ..ControlRequest::with_id(ControlAction::Heartbeat, id)
            },
            "barista_extend" => ControlRequest {
                seconds: args["seconds"].as_f64(),
                ..ControlRequest::with_id(ControlAction::Extend, id)
            },
            _ => ControlRequest::with_id(ControlAction::Release, id),
        };
        let reply = self.connection.send(&request).ok().filter(|r| r.ok).ok_or("rejected")?;
        if name == "barista_release" {
            client.owned.remove(id);
            if client.released.len() >= 128 {
                client.released.pop_front();
            }
            client.released.push_back(id.to_owned());
        }
        let mut result = json!({"ok":true});
        if let Some(s) = reply.session {
            if name == "barista_acquire" {
                client.owned.insert(s.id.clone());
            }
            result["session"] = client.session(&s);
        }
        Ok(result)
    }
}

impl Client {
    fn session(&self, lease: &CoffeeLease) -> Value {
        let mut row = json!(lease);
        let owned = self.owned.contains(&lease.id);
        row["owned"] = json!(owned);
        row.as_object_mut().unwrap().retain(|k, _| {
            !matches!(k.as_str(), "processIdentity" | "processID") && (owned || !matches!(k.as_str(), "title" | "message" | "id"))
        });
        row
    }
    fn sessions(&self, name: &str, state: &SessionSnapshot) -> Value {
        let mut active: Vec<_> = state.sessions.iter().map(|s| self.session(s)).collect();
        let history: Vec<_> = state
            .history
            .iter()
            .map(|s| json!({"source":s.source,"reason":s.reason,"startedAt":format_date(s.started_at),"endedAt":format_date(s.ended_at)}))
            .collect();
        match name {
            "barista_sessions" => json!({"sessions":active}),
            "barista_history" => json!({"history":history}),
            "barista_activity" => {
                active.extend(history);
                active.sort_by(|a, b| b["startedAt"].as_str().cmp(&a["startedAt"].as_str()));
                json!({"activity":active})
            }
            _ => {
                json!({"ok":true,"state":{"awake":state.awake,"displayAwake":state.display_awake,"batteryBlocked":state.battery_blocked,"batteryThreshold":state.battery_threshold,"sessionCount":active.len(),"sessions":&active[..active.len().min(20)]}})
            }
        }
    }
}

fn rows(value: &Value) -> &[Value] {
    value.as_array().map(Vec::as_slice).unwrap_or_default()
}
fn name(t: &Value) -> String {
    format!("barista_{}", t["name"].as_str().unwrap())
}
fn uri(t: &Value) -> String {
    format!("barista://{}", t["name"].as_str().unwrap())
}
fn metadata(t: &Value) -> Value {
    let mut properties = json!({});
    for arg in rows(&t["args"]) {
        let key = arg.as_str().unwrap();
        properties[key] = CATALOG["arguments"][key].clone();
    }
    if t["list"].is_string() {
        for key in ["limit", "cursor"] {
            properties[key] = CATALOG["arguments"][key].clone();
        }
        properties["fields"] = json!({"type":"array","minItems":1,"uniqueItems":true,"items":{"type":"string","enum":t["fields"]}});
    }
    let read = !rows(&t["access"]).contains(&json!("sessionControl"));
    json!({"name":name(t),"description":t["description"],"inputSchema":{"type":"object","additionalProperties":false,"required":rows(&t["required"]),"properties":properties},
        "annotations":{"readOnlyHint":read,"destructiveHint":false,"idempotentHint":read||t["name"]=="release","openWorldHint":false}})
}

fn valid(s: &Value, v: &Value) -> bool {
    match s["type"].as_str() {
        Some("string") => v.as_str().is_some_and(|text| {
            let n = text.chars().count() as u64;
            n >= s["minLength"].as_u64().unwrap_or(0)
                && n <= s["maxLength"].as_u64().unwrap_or(128)
                && (!s["enum"].is_array() || rows(&s["enum"]).contains(v))
                && (!s["pattern"].is_string() || text.bytes().all(|b| b.is_ascii_digit()))
        }),
        Some("array") => {
            !rows(v).is_empty()
                && rows(v)
                    .iter()
                    .enumerate()
                    .all(|(i, x)| rows(&s["items"]["enum"]).contains(x) && !rows(v)[..i].contains(x))
        }
        Some("boolean") => v.is_boolean(),
        Some("number" | "integer") => v.as_f64().is_some_and(|n| {
            n.is_finite()
                && (s["type"] != "integer" || n.fract() == 0.0)
                && n >= s["minimum"].as_f64().unwrap_or(f64::NEG_INFINITY)
                && n > s["exclusiveMinimum"].as_f64().unwrap_or(f64::NEG_INFINITY)
                && n <= s["maximum"].as_f64().unwrap_or(f64::INFINITY)
        }),
        _ => false,
    }
}

fn page(data: &mut Value, key: &str, args: &Value) -> std::result::Result<(), &'static str> {
    let items = data[key].take();
    let all = rows(&items);
    let offset = args["cursor"].as_str().and_then(|s| s.parse::<usize>().ok()).unwrap_or_default();
    if offset > all.len() {
        return Err("invalid_argument");
    }
    let limit = args["limit"].as_f64().unwrap_or(if key == "projects" { 15.0 } else { 30.0 }) as usize;
    let mut bytes = 0;
    let mut page = Vec::new();
    for mut row in all.iter().skip(offset).take(limit).cloned() {
        if let Some(fields) = args["fields"].as_array() {
            row.as_object_mut().unwrap().retain(|k, _| fields.iter().any(|f| f == k));
        }
        bytes += row.to_string().len() + 1;
        if bytes > 24000 {
            break;
        }
        page.push(row);
    }
    if offset + page.len() < all.len() {
        if page.is_empty() {
            return Err("too_large");
        }
        data["nextCursor"] = json!((offset + page.len()).to_string());
    }
    data[key] = Value::Array(page);
    Ok(())
}

fn emit(message: Value) {
    let mut line = message.to_string();
    if line.len() > MAX_BYTES {
        line = json!({"jsonrpc":"2.0","id":message["id"],"error":{"code":-32603,"message":"Response too large."}}).to_string();
    }
    let mut out = std::io::stdout().lock();
    let _ = writeln!(out, "{line}");
    let _ = out.flush();
}

fn audit(tool: &str, outcome: &str) {
    use std::fs::{self, OpenOptions};
    let dir = usage::data_dir();
    if fs::create_dir_all(&dir).is_err() {
        return;
    }
    let path = dir.join("mcp-calls.jsonl");
    if path.symlink_metadata().is_ok_and(|m| !m.is_file()) {
        return;
    }
    let mut options = OpenOptions::new();
    options.create(true).append(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600).custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    let Ok(mut file) = options.open(path) else { return };
    let Ok(meta) = file.metadata() else { return };
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if meta.nlink() != 1 {
            return;
        }
    }
    if meta.len() >= 262144 && file.set_len(0).is_err() {
        return;
    }
    let _ = file.write_all(format!("{}\n", json!({"at":format_date(now()),"tool":tool,"result":outcome})).as_bytes());
}
