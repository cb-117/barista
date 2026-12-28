use super::{rows, Client};
use crate::models::{format_date, now, parse_date, SessionSnapshot};
use crate::usage::{self, Period};
use serde_json::{json, Value};
use std::{collections::BTreeMap, time::Instant};
pub mod prompts;

impl Client {
    pub(super) fn insights(&mut self, name: &str, args: &Value, state: &SessionSnapshot) -> Result<Value, &'static str> {
        match name {
            "prompts" => return Ok(json!({"prompts":prompts::recent(args)})),
            "system" => return Ok(sampled_health()),
            "capacity" => return Ok(capacity(&sampled_health())),
            _ => {}
        }
        if self.snapshot.as_ref().is_none_or(|(at, _)| at.elapsed().as_secs() >= 60) {
            let logs = usage::collect();
            let mut report = usage::build(&logs, &[Period::Today, Period::Week, Period::Month, Period::All]);
            report["activeDays"] = json!(usage::active_days(&usage::desktop_index(&logs, &report, true)));
            self.snapshot = Some((Instant::now(), report));
        }
        let report = &self.snapshot.as_ref().unwrap().1;
        let period = |key: &str| rows(&report["periods"]).iter().find(|p| p["id"] == key).unwrap();
        let p = period(args["period"].as_str().unwrap_or("week"));
        let agents = rows(&p["agents"]);
        let summary = |r: &Value| json!({"id":r["id"],"activeSeconds":r["activeSeconds"],"totalTokens":r["totalTokens"],"estimatedCost":r["estimatedCost"]});
        let mut plans = report["limits"].clone();
        if let Some(data) = plans.as_array_mut() {
            for plan in data {
                if let Some(windows) = plan["windows"].as_array_mut() {
                    for w in windows {
                        w["runsOutAt"] = w["limitAt"].clone();
                    }
                }
            }
        }
        let mut output = match name {
            "usage" => {
                let mut row = p.clone();
                row.as_object_mut().unwrap().remove("projects");
                json!({"periods":[row],"limits":report["limits"],"estimateNote":report["estimateNote"]})
            }
            "overview" => json!({"awake":state.awake,"sessionCount":state.sessions.len(),"today":summary(period("today")),"plans":plans}),
            "limits" => json!({"plans":plans}),
            "preflight" | "recommendations" => advice(args, &plans),
            "forecast" => {
                let mut forecasts = vec![];
                for plan in rows(&plans) {
                    for w in rows(&plan["windows"]) {
                        let forecast = if w["usedPercent"].as_f64().unwrap_or_default() >= 100.0 {
                            "Used up.".to_owned()
                        } else if let Some(date) = w["limitAt"].as_str() {
                            format!("On pace to run out at {date}, before it resets.")
                        } else if let Some(date) = w["resetsAt"].as_str() {
                            format!("On pace to last until it resets at {date}.")
                        } else {
                            "No reset time reported.".to_owned()
                        };
                        forecasts.push(json!({"agent":plan["agent"],"label":w["label"],"forecast":forecast}));
                    }
                }
                json!({"forecast":forecasts})
            }
            "compare" => json!({"period":summary(p),"baseline":summary(period(args["baseline"].as_str().unwrap_or("month")))}),
            "agents" | "spend" => {
                let summaries:Vec<_>=agents.iter().map(|a|json!({"agent":a["agent"],"tokens":a["totalTokens"],"sessions":a["sessions"],"estimatedCost":a["estimatedCost"]})).collect();
                let mut result = json!({"period":p["id"],"agents":summaries});
                if name == "agents" {
                    result["agents"] = Value::Array(
                        crate::hooks::HookAgent::SUPPORTED
                            .into_iter()
                            .map(|agent| {
                                let metrics = agents.iter().find(|row| row["agent"] == agent.name()).unwrap_or(&Value::Null);
                                json!({"agent":agent.name(), "name":agent.display_name(), "sessions":metrics["sessions"],
                               "tokens":metrics["totalTokens"], "estimatedCost":metrics["estimatedCost"]})
                            })
                            .collect(),
                    );
                }
                if name == "spend" {
                    let sum = |key: &str| agents.iter().filter_map(|a| a[key].as_u64()).sum::<u64>();
                    let mut models:Vec<_>=agents.iter().flat_map(|a|rows(&a["models"]).iter().map(move|m|json!({"model":m["model"],"agent":a["agent"],"tokens":m["totalTokens"],"estimatedCost":m["estimatedCost"]}))).collect();
                    let cost = |v: &Value| v["estimatedCost"].as_f64().unwrap_or_default();
                    models.sort_by(|a, b| cost(b).total_cmp(&cost(a)));
                    models.truncate(20);
                    result["models"] = json!(models);
                    result["totalTokens"] = p["totalTokens"].clone();
                    result["estimatedCost"] = p["estimatedCost"].clone();
                    result["note"] = report["estimateNote"].clone();
                    result["tokensByType"] = json!({"input":sum("inputTokens"),"output":sum("outputTokens"),"cacheRead":sum("cacheReadTokens"),"cacheWrite":sum("cacheWriteTokens")});
                }
                result
            }
            "projects" => json!({"period":p["id"],"projects":rows(&p["projects"]).iter().map(|r|json!({
            "name":r["name"],"tokens":r["totalTokens"],"estimatedCost":r["estimatedCost"],"sessions":r["sessions"],
            "activeMinutes":r["activeSeconds"].as_u64().unwrap_or_default()/60,
            "agents":rows(&r["agents"]).iter().map(|a|&a["agent"]).collect::<Vec<_>>()
        })).collect::<Vec<_>>()}),
            "days" | "anomalies" => {
                let days = daily(report);
                if name == "anomalies" {
                    let mut values: Vec<_> = days.values().map(|d| d.1 as f64).filter(|n| *n > 0.0).collect();
                    let mut spikes = vec![];
                    if values.len() >= 5 {
                        values.sort_by(f64::total_cmp);
                        let median = values[values.len() / 2];
                        let mean = values.iter().sum::<f64>() / values.len() as f64;
                        let deviation = (values.iter().map(|v| (v - mean).powi(2)).sum::<f64>() / values.len() as f64).sqrt();
                        for (date, (_, n, _)) in days.into_iter().rev() {
                            if n as f64 > (mean + 2.0 * deviation).max(2.0 * median) {
                                spikes.push(json!({"date":date,"tokens":n,"times":(10.0*n as f64/median).round()/10.0}));
                            }
                        }
                    }
                    json!({"spikes":spikes})
                } else {
                    let count = args["days"].as_f64().unwrap_or(14.0) as usize;
                    json!({"days":days.into_iter().rev().take(count).map(|(date,(seconds,tokens,cost))|json!({"date":date,"activeMinutes":seconds/60,"tokens":tokens,"estimatedCost":cost})).collect::<Vec<_>>()})
                }
            }
            _ => return Err("unavailable"),
        };
        output["generatedAt"] = report["generatedAt"].clone();
        output["freshForSeconds"] = json!(60);
        Ok(output)
    }
}

/// Active seconds, tokens and cost per date, including days that have only one of them.
fn daily(report: &Value) -> BTreeMap<&str, (u64, u64, f64)> {
    let mut days: BTreeMap<&str, (u64, u64, f64)> = BTreeMap::new();
    for (date, seconds) in report["activeDays"].as_object().into_iter().flatten() {
        days.entry(date).or_default().0 = seconds.as_u64().unwrap_or_default();
    }
    let all = rows(&report["periods"]).iter().find(|p| p["id"] == "all").unwrap_or(&Value::Null);
    for day in rows(&all["projects"]).iter().flat_map(|project| rows(&project["days"])) {
        let entry = days.entry(day["date"].as_str().unwrap_or_default()).or_default();
        entry.1 += day["totalTokens"].as_u64().unwrap_or_default();
        entry.2 += day["estimatedCost"].as_f64().unwrap_or_default();
    }
    days
}

#[cfg(target_os = "linux")]
fn memory() -> Option<(u64, u64)> {
    let info = std::fs::read_to_string("/proc/meminfo").ok()?;
    let read = |key: &str| {
        info.lines()
            .find_map(|s| s.strip_prefix(key))?
            .split_whitespace()
            .next()?
            .parse::<u64>()
            .ok()?
            .checked_mul(1024)
    };
    Some((read("MemTotal:")?, read("MemAvailable:")?))
}

#[cfg(windows)]
fn memory() -> Option<(u64, u64)> {
    // MEMORYSTATUSEX contains two DWORDs followed by seven DWORDLONGs.
    #[repr(C)]
    struct Memory {
        length: u32,
        load: u32,
        total: u64,
        available: u64,
        remaining: [u64; 5],
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn GlobalMemoryStatusEx(value: *mut Memory) -> i32;
    }
    let mut m = Memory {
        length: std::mem::size_of::<Memory>() as u32,
        load: 0,
        total: 0,
        available: 0,
        remaining: [0; 5],
    };
    // SAFETY: the synchronous call writes to our initialized MEMORYSTATUSEX buffer.
    (unsafe { GlobalMemoryStatusEx(&mut m) } != 0).then_some((m.total, m.available))
}

#[cfg(not(any(windows, target_os = "linux")))]
fn memory() -> Option<(u64, u64)> {
    None
}

/// Total ticks and idle ticks since boot.
type Ticks = (u64, u64);

#[cfg(any(test, target_os = "linux"))]
fn parse_cpu(line: &str) -> Option<Ticks> {
    let mut fields = line.split_whitespace();
    if fields.next()? != "cpu" {
        return None;
    }
    // guest and guest_nice are already accounted for under user and nice.
    let ticks: Vec<u64> = fields.take(8).map(str::parse).collect::<std::result::Result<_, _>>().ok()?;
    let idle = ticks.get(3)?.checked_add(*ticks.get(4)?)?;
    Some((ticks.into_iter().try_fold(0u64, u64::checked_add)?, idle))
}

#[cfg(target_os = "linux")]
fn ticks() -> Option<Ticks> {
    use std::io::BufRead;
    let mut line = String::new();
    std::io::BufReader::new(std::fs::File::open("/proc/stat").ok()?)
        .read_line(&mut line)
        .ok()?;
    parse_cpu(&line)
}

#[cfg(windows)]
fn ticks() -> Option<Ticks> {
    use windows_sys::Win32::Foundation::FILETIME;
    #[link(name = "kernel32")]
    extern "system" {
        fn GetSystemTimes(idle: *mut FILETIME, kernel: *mut FILETIME, user: *mut FILETIME) -> i32;
    }
    let zero = FILETIME {
        dwLowDateTime: 0,
        dwHighDateTime: 0,
    };
    let (mut idle, mut kernel, mut user) = (zero, zero, zero);
    // SAFETY: the synchronous call writes only to the three stack-owned FILETIME values.
    if unsafe { GetSystemTimes(&mut idle, &mut kernel, &mut user) } == 0 {
        return None;
    }
    let value = |t: FILETIME| (u64::from(t.dwHighDateTime) << 32) | u64::from(t.dwLowDateTime);
    // Kernel time already includes idle time.
    Some((value(kernel).checked_add(value(user))?, value(idle)))
}

#[cfg(not(any(windows, target_os = "linux")))]
fn ticks() -> Option<Ticks> {
    None
}

fn utilization(old: Ticks, current: Ticks) -> Option<f64> {
    let total = current.0.checked_sub(old.0)?;
    let idle = current.1.checked_sub(old.1)?;
    let busy = total.checked_sub(idle)?;
    (total > 0).then(|| (10000.0 * busy as f64 / total as f64).round() / 100.0)
}

/// For polling UI. A missing first sample or counter discontinuity is unknown.
pub fn health() -> Value {
    static LAST: std::sync::Mutex<Option<Ticks>> = std::sync::Mutex::new(None);
    let cpu = LAST.lock().ok().and_then(|mut last| {
        let current = ticks();
        let prior = std::mem::replace(&mut *last, current);
        utilization(prior?, current?)
    });
    metrics(cpu)
}

/// One-shot MCP/worker sample. Keep this off the UI thread.
pub fn sampled_health() -> Value {
    let cpu = ticks().and_then(|first| {
        std::thread::sleep(std::time::Duration::from_millis(100));
        utilization(first, ticks()?)
    });
    metrics(cpu)
}

fn metrics(cpu: Option<f64>) -> Value {
    let battery = crate::system::battery();
    let mut result = json!({"cores":std::thread::available_parallelism().ok().map(|n|n.get()),
        "power":{"onBattery":battery.as_ref().map(|b|b.on_battery),"batteryPercent":battery.map(|b|b.percent)},
        "thermal":null,"cpuPercent":cpu,"loadAverage":[],"memory":null});
    if let Some((total, available)) = memory() {
        if total > 0 && available <= total {
            result["memory"] = json!({"totalBytes":total,"usedBytes":total-available,"availableBytes":available,"percent":100.0*(total-available) as f64/total as f64});
        }
    }
    #[cfg(target_os = "linux")]
    if let Ok(load) = std::fs::read_to_string("/proc/loadavg") {
        result["loadAverage"] = json!(load
            .split_whitespace()
            .take(3)
            .filter_map(|s| s.parse::<f64>().ok())
            .collect::<Vec<_>>());
    }
    result
}

pub fn capacity(metrics: &Value) -> Value {
    let mut unknowns = vec!["thermal pressure"];
    let mut limits = vec![];
    let cores = metrics["cores"].as_u64().unwrap_or(1);
    let mut agents = (cores / 2).clamp(1, 12);
    let cpu = metrics["cpuPercent"].as_f64();
    let load = metrics["loadAverage"][0].as_f64();
    if cpu.is_none() {
        unknowns.push("CPU usage")
    }
    if metrics["cores"].as_u64().is_none() {
        unknowns.push("core count")
    }
    if cpu.is_some_and(|v| v >= 90.0) || load.is_some_and(|v| v > cores as f64) {
        agents = (agents / 2).max(1);
        limits.push("high CPU load");
    }
    if let Some(bytes) = metrics["memory"]["availableBytes"].as_u64() {
        agents = agents.min(bytes / 1_500_000_000);
    } else {
        unknowns.push("available memory");
        agents = agents.min(2)
    }
    if metrics["power"]["onBattery"] == true {
        agents = agents.min((agents / 2).max(1));
        limits.push("on battery");
        if metrics["power"]["batteryPercent"].as_i64().unwrap_or(100) <= 20 {
            agents = agents.min(1)
        }
    }
    json!({"agents":agents,"limits":limits,"unknowns":unknowns})
}

pub fn advice(args: &Value, plans: &Value) -> Value {
    preflight(args, &capacity(&sampled_health()), plans)
}

fn preflight(args: &Value, capacity: &Value, plans: &Value) -> Value {
    let requested = args["agents"].as_f64().unwrap_or(1.0) as u64;
    let mut recommended = requested.min(capacity["agents"].as_u64().unwrap_or(0));
    let mut reasons = rows(&capacity["limits"]).to_vec();
    let mut unknowns = rows(&capacity["unknowns"]).to_vec();
    let end = now() + args["minutes"].as_f64().unwrap_or(60.0) * 60.0;
    let mut has_plan = false;
    let mut available = false;
    for plan in rows(plans) {
        if plan["observedAt"]
            .as_str()
            .and_then(parse_date)
            .is_some_and(|at| now() - at > 900.0)
        {
            unknowns.push(json!("stale plan data"))
        }
        // Extra usage is an optional budget on top of a plan. Spending it all doesn't use up the plan.
        let windows: Vec<&Value> = rows(&plan["windows"]).iter().filter(|w| w["id"] != "extra_usage").collect();
        let used_up = |w: &Value| w["usedPercent"].as_f64().is_some_and(|used| used > 95.0);
        // One used-up window stops its agent, whatever its other windows have left.
        available |= windows.iter().any(|w| w["usedPercent"].is_number()) && !windows.iter().any(|w| used_up(w));
        for w in windows {
            let Some(used) = w["usedPercent"].as_f64() else { continue };
            has_plan = true;
            if used_up(w) {
                reasons.push(json!("plan nearly exhausted"));
                continue;
            }
            if w["limitAt"].as_str().and_then(parse_date).is_some_and(|at| at < end) {
                recommended = recommended.min((recommended / 2).max(1));
                reasons.push(json!("plan forecast to run out during work"));
            } else if used > 80.0 {
                recommended = recommended.min(2);
                reasons.push(json!("less than 20% remaining"))
            }
        }
    }
    if !has_plan {
        unknowns.push(json!("plan limits"))
    } else if !available {
        recommended = 0
    }
    let decision = if recommended == 0 {
        "defer"
    } else if recommended < requested {
        "reduce_concurrency"
    } else {
        "proceed"
    };
    let message = if recommended == 0 {
        "Reassess in 15 minutes".to_owned()
    } else {
        format!("Run {recommended} concurrent agents")
    };
    json!({"decision":decision,"recommendedAgents":recommended,"reasons":reasons,"recommendations":[message],"confidence":if unknowns.len()>1{"low"}else{"medium"},"unknowns":unknowns})
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn spent_extra_usage_does_not_block_a_plan() {
        let window = |id: &str, used: f64| json!({"id":id,"usedPercent":used});
        let capacity = json!({"agents":4,"limits":[],"unknowns":[]});
        let args = json!({"agents":2,"minutes":30});
        let plans = json!([{"windows":[window("five_hour", 0.0), window("extra_usage", 100.0)]}]);
        assert_eq!(preflight(&args, &capacity, &plans)["decision"], "proceed");
        let plans = json!([{"windows":[window("five_hour", 100.0), window("extra_usage", 0.0)]}]);
        assert_eq!(preflight(&args, &capacity, &plans)["decision"], "defer");
    }
    #[test]
    fn days_with_only_activity_or_only_usage_are_listed() {
        let report = json!({"activeDays":{"2026-12-08":300},"periods":[{"id":"all","projects":[
            {"days":[{"date":"2026-12-09","totalTokens":5,"estimatedCost":0.5}]},{"days":[{"date":"2026-12-09","totalTokens":2}]}]}]});
        let days = daily(&report);
        assert_eq!(days["2026-12-08"], (300, 0, 0.0));
        assert_eq!(days["2026-12-09"], (0, 7, 0.5));
    }
    #[test]
    fn samples_skip_guest_duplicates_and_reject_discontinuous_counters() {
        assert_eq!(parse_cpu("cpu 10 20 30 40 5 6 7 8 90 100"), Some((126, 45)));
        assert_eq!(parse_cpu("cpu 10 20"), None);
        assert_eq!(utilization((100, 50), (200, 80)), Some(70.0));
        assert_eq!(utilization((100, 50), (200, 200)), None);
        assert_eq!(utilization((100, 50), (100, 50)), None);
        assert_eq!(utilization((100, 50), (90, 30)), None);
    }
    #[test]
    fn missing_counters_are_unknown_and_busy_processors_limit_advice() {
        let mut data = json!({"cores":8,"memory":{"availableBytes":16000000000_u64}});
        let missing = capacity(&data);
        assert!(rows(&missing["unknowns"]).contains(&json!("CPU usage")));
        data["cpuPercent"] = json!(98.0);
        assert!(capacity(&data)["agents"].as_u64().unwrap() < 4);
    }
}
