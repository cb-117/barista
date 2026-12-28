//! When to send session reminders. The rules match the Mac's ReminderState and Advisor.spikes.
use serde_json::Value;
use std::collections::BTreeMap;

/// Agents running at once before Barista mentions it.
pub const BUSY_AGENTS: usize = 5;

#[derive(Default)]
pub struct Reminders {
    warned: Option<f64>,
    busy: bool,
    last_busy: Option<f64>,
}

impl Reminders {
    /// Once per end time, in a timer's last five minutes. Timers that short get no reminder.
    pub fn timer_due(&mut self, started: f64, end: Option<f64>, now: f64) -> bool {
        let Some(end) = end else { return false };
        if end - started <= 300.0 || self.warned == Some(end) || end <= now || end - now > 300.0 {
            return false;
        }
        self.warned = Some(end);
        true
    }

    /// Once when many agents become active, and at most every 30 minutes if the count wavers.
    pub fn busy_due(&mut self, agents: usize, now: f64) -> bool {
        let began = agents >= BUSY_AGENTS && !self.busy;
        self.busy = agents >= BUSY_AGENTS;
        if !began || self.last_busy.is_some_and(|last| now - last < 1800.0) {
            return false;
        }
        self.last_busy = Some(now);
        true
    }
}

/// How many times the median active day today's tokens are, if today stands out from the last 30
/// days with activity.
pub fn spike(report: &Value, today: &str) -> Option<f64> {
    let all = report["periods"].as_array()?.iter().find(|p| p["id"] == "all")?;
    let mut days: BTreeMap<&str, f64> = BTreeMap::new();
    for day in all["projects"].as_array()?.iter().filter_map(|p| p["days"].as_array()).flatten() {
        *days.entry(day["date"].as_str()?).or_default() += day["totalTokens"].as_f64().unwrap_or(0.0);
    }
    let recent: Vec<_> = days.into_iter().rev().take(30).collect();
    let value = recent.iter().find(|(date, _)| *date == today)?.1;
    let mut active: Vec<f64> = recent.iter().map(|(_, value)| *value).filter(|value| *value > 0.0).collect();
    if active.len() < 5 {
        return None;
    }
    active.sort_by(f64::total_cmp);
    let count = active.len() as f64;
    let mean = active.iter().sum::<f64>() / count;
    let deviation = (active.iter().map(|v| (v - mean).powi(2)).sum::<f64>() / count).sqrt();
    let median = active[active.len() / 2];
    (value > mean + 2.0 * deviation && value > 2.0 * median).then(|| (value / median * 10.0).round() / 10.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn a_timer_is_mentioned_once_near_its_end() {
        let mut r = Reminders::default();
        assert!(!r.timer_due(0.0, None, 10.0));
        assert!(!r.timer_due(0.0, Some(3600.0), 3000.0));
        assert!(r.timer_due(0.0, Some(3600.0), 3310.0));
        assert!(!r.timer_due(0.0, Some(3600.0), 3400.0));
        assert!(r.timer_due(0.0, Some(4500.0), 4300.0), "an extended timer has a new end");
        assert!(!r.timer_due(0.0, Some(300.0), 100.0));
    }

    #[test]
    fn busy_agents_are_mentioned_once_per_episode() {
        let mut r = Reminders::default();
        assert!(!r.busy_due(4, 0.0));
        assert!(r.busy_due(5, 10.0));
        assert!(!r.busy_due(6, 20.0));
        assert!(!r.busy_due(4, 30.0) && !r.busy_due(5, 40.0));
        assert!(!r.busy_due(0, 50.0) && r.busy_due(5, 2000.0));
    }

    #[test]
    fn a_spike_needs_history_and_a_clear_jump() {
        let report = |today: u64| {
            let mut days: Vec<_> = (1..=8)
                .map(|d| json!({"date":format!("2026-12-0{d}"),"totalTokens":100 + d}))
                .collect();
            days.push(json!({"date":"2026-12-09","totalTokens":today}));
            json!({"periods":[{"id":"all","projects":[{"days":days}]}]})
        };
        assert_eq!(spike(&report(1050), "2026-12-09"), Some(10.0));
        assert_eq!(spike(&report(120), "2026-12-09"), None);
        assert_eq!(spike(&report(1050), "2026-12-10"), None);
        assert_eq!(spike(&json!({"periods":[]}), "2026-12-09"), None);
    }
}
