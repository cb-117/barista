//! Local wall-clock schedules and explicit process holds.
use barista_core::{session::AwakeSession, CoffeeError, EndReason, Result, SessionSource};
use chrono::{DateTime, Datelike, Local, NaiveDate, TimeZone, Timelike};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Rule {
    /// Sunday is day 1. Start and end are local minutes after midnight.
    pub days: Vec<u8>,
    pub start: u16,
    pub end: u16,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Schedule {
    pub enabled: bool,
    pub rules: Vec<Rule>,
    pub keep_display_awake: bool,
    pub paused_until: Option<i64>,
    pub lease_id: Option<String>,
}

impl Default for Schedule {
    fn default() -> Self {
        Self {
            enabled: false,
            rules: vec![Rule {
                days: vec![2, 3, 4, 5, 6],
                start: 480,
                end: 1020,
            }],
            keep_display_awake: false,
            paused_until: None,
            lease_id: None,
        }
    }
}

/// Choose the first occurrence at fall-back, or the first valid minute after a spring gap.
fn wall_time(day: NaiveDate, minute: u16) -> Option<i64> {
    if minute >= 1440 {
        return None;
    }
    let target = day.and_hms_opt(u32::from(minute / 60), u32::from(minute % 60), 0)?;
    (0..=180).find_map(|step| {
        let dt = target.checked_add_signed(chrono::Duration::minutes(step))?;
        Local.from_local_datetime(&dt).earliest().map(|t| t.timestamp())
    })
}

impl Schedule {
    pub fn active_until(&self, now: &DateTime<Local>) -> Option<i64> {
        if !self.enabled {
            return None;
        }
        let today = now.date_naive();
        let mut windows = Vec::new();
        for day in today.pred_opt()?.iter_days().take(10) {
            for rule in &self.rules {
                if !rule.days.contains(&(day.weekday().number_from_sunday() as u8)) {
                    continue;
                }
                let close = if rule.end <= rule.start { day.succ_opt()? } else { day };
                if let (Some(a), Some(b)) = (wall_time(day, rule.start), wall_time(close, rule.end)) {
                    if b > a {
                        windows.push((a, b));
                    }
                }
            }
        }
        windows.sort_unstable();
        let mut end = now.timestamp();
        for (a, b) in windows {
            if a > end {
                break;
            }
            end = end.max(b);
        }
        if end == now.timestamp() {
            return None;
        }
        let next_week = wall_time(
            today.checked_add_days(chrono::Days::new(7))?,
            (now.hour() * 60 + now.minute()) as u16,
        )?;
        Some(if end > next_week { i64::MAX } else { end })
    }
}

/// Call after refreshing the session clock and immediately after an explicit stop.
/// Returns true only when the schedule state needs saving.
pub fn tick(s: &mut AwakeSession, schedule: &mut Schedule) -> bool {
    let previous = schedule.lease_id.clone();
    let prior_pause = schedule.paused_until;
    let Some(now) = Local.timestamp_opt(s.clock().floor() as i64, 0).single() else {
        return false;
    };
    let mut current = s
        .sessions()
        .iter()
        .find(|lease| lease.source == SessionSource::Application && lease.title == "Scheduled hours" && lease.process_id.is_none())
        .cloned();
    let end = schedule.active_until(&now);
    if current.is_none() {
        if let Some(stopped_at) = previous.as_deref().and_then(|id| {
            s.stopped_at(id).or_else(|| {
                s.history()
                    .iter()
                    .find(|h| h.id == id && matches!(h.reason, EndReason::Stopped | EndReason::Released))
                    .map(|h| h.ended_at)
            })
        }) {
            schedule.paused_until = Local
                .timestamp_opt(stopped_at.floor() as i64, 0)
                .single()
                .and_then(|at| schedule.active_until(&at));
        }
    }
    if end.is_none() || schedule.paused_until.is_some_and(|t| t <= now.timestamp()) {
        schedule.paused_until = None;
    }
    let duration = end
        .filter(|_| schedule.paused_until.is_none() && !s.battery_blocked())
        .map(|t| (t as f64 - s.clock()).min(86400.0))
        .filter(|d| *d > 0.0);
    if current
        .as_ref()
        .is_some_and(|c| duration.is_none() || c.keep_display_awake != schedule.keep_display_awake)
    {
        if let Some(c) = current.take() {
            s.release(&c.id);
        }
    }
    if let Some(seconds) = duration {
        if let Some(c) = &current {
            if (c.expires_at.unwrap_or(0.0) - (s.clock() + seconds)).abs() > 1.0 {
                s.renew(&c.id, seconds);
            }
        } else {
            current = s
                .acquire(
                    "Scheduled hours",
                    SessionSource::Application,
                    Some(seconds),
                    schedule.keep_display_awake,
                    None,
                    None,
                    false,
                )
                .ok();
        }
    }
    schedule.lease_id = current.map(|c| c.id);
    schedule.lease_id != previous || schedule.paused_until != prior_pause
}

/// The service checks process start time again on refresh to prevent PID reuse.
pub fn hold_app(s: &mut AwakeSession, pid: i32, minutes: Option<u16>, display: bool) -> Result<String> {
    if pid <= 0 || minutes.is_some_and(|n| !(1..=1440).contains(&n)) {
        return Err(CoffeeError::msg("Choose a live process and a duration from 1 to 1440 minutes."));
    }
    let duration = minutes.map(|v| f64::from(v) * 60.0);
    s.acquire(
        &format!("While process {pid} runs"),
        SessionSource::Application,
        duration,
        display,
        Some(pid),
        duration,
        false,
    )
    .map(|lease| lease.id)
}

pub fn until(s: &mut AwakeSession, minute: u16) -> Result<()> {
    s.refresh();
    let invalid = || CoffeeError::msg("Choose a valid local end time within 24 hours.");
    let today = Local
        .timestamp_opt(s.clock().floor() as i64, 0)
        .single()
        .ok_or_else(invalid)?
        .date_naive();
    let end = [today, today.succ_opt().ok_or_else(invalid)?]
        .into_iter()
        .filter_map(|d| wall_time(d, minute))
        .map(|v| v as f64 - s.clock())
        .find(|n| *n > 0.0 && *n <= 86400.0)
        .ok_or_else(invalid)?;
    s.acquire(
        "My coffee break",
        SessionSource::Manual,
        Some(end),
        s.keep_display_awake(),
        None,
        None,
        true,
    )
    .map(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;
    use barista_core::power::FakePower;
    use std::sync::{
        atomic::{AtomicI64, Ordering},
        Arc,
    };
    fn monday(hour: u32) -> DateTime<Local> {
        Local.with_ymd_and_hms(2026, 1, 5, hour, 0, 0).earliest().unwrap()
    }
    fn session(clock: Arc<AtomicI64>) -> AwakeSession {
        AwakeSession::with_providers(
            Box::<FakePower>::default(),
            Box::new(move || clock.load(Ordering::Relaxed) as f64),
            Box::new(|pid| (pid == 42).then(|| "started".into())),
            Box::new(|| None),
        )
    }
    #[test]
    fn overnight_and_adjacent_intervals_are_one_window() {
        let mut schedule = Schedule::default();
        assert_eq!(schedule.active_until(&monday(8)), None);
        schedule.enabled = true;
        schedule.rules.push(Rule {
            days: vec![1],
            start: 1320,
            end: 480,
        });
        assert_eq!(schedule.active_until(&monday(3)), Some(monday(17).timestamp()));
        assert_eq!(schedule.active_until(&monday(17)), None);
        schedule.rules = vec![Rule {
            days: (1..=7).collect(),
            start: 0,
            end: 0,
        }];
        assert_eq!(schedule.active_until(&monday(9)), Some(i64::MAX));
    }

    #[test]
    fn user_stop_pauses_the_current_window_only() {
        let clock = Arc::new(AtomicI64::new(monday(10).timestamp()));
        let mut s = session(clock.clone());
        let mut schedule = Schedule {
            enabled: true,
            ..Default::default()
        };
        s.start(None);
        assert!(tick(&mut s, &mut schedule));
        assert_eq!(s.sessions().len(), 2);
        s.cancel(schedule.lease_id.as_deref().unwrap());
        assert!(tick(&mut s, &mut schedule));
        assert_eq!(schedule.paused_until, Some(monday(17).timestamp()));
        assert!(s.manual_session().is_some());
        clock.fetch_add(86400, Ordering::Relaxed);
        s.refresh();
        assert!(tick(&mut s, &mut schedule));
        assert_eq!(s.sessions().len(), 2);
        schedule.enabled = false;
        tick(&mut s, &mut schedule);
        assert_eq!(s.sessions().len(), 1);
        assert!(s.manual_session().is_some());
    }

    #[test]
    fn remote_stop_pauses_the_schedule_even_when_the_history_is_full() {
        let mut s = session(Arc::new(AtomicI64::new(monday(10).timestamp())));
        let mut schedule = Schedule {
            enabled: true,
            ..Default::default()
        };
        assert!(tick(&mut s, &mut schedule));
        for _ in 0..21 {
            s.acquire("Build", SessionSource::Agent, Some(120.0), false, None, None, false)
                .unwrap();
        }
        let ids: Vec<_> = s.sessions().iter().map(|s| s.id.clone()).collect();
        let stop = serde_json::from_value(serde_json::json!({"action":"cancel","ids": ids})).unwrap();
        assert!(s.handle(stop).ok);
        tick(&mut s, &mut schedule);
        assert_eq!(schedule.paused_until, Some(monday(17).timestamp()));
        assert!(!s.is_active());
    }

    #[test]
    fn full_day_rule_is_active_even_a_week_before_a_dst_gap() {
        let at = Local.with_ymd_and_hms(2026, 3, 1, 2, 30, 0).earliest().unwrap();
        let schedule = Schedule {
            enabled: true,
            rules: vec![Rule {
                days: (1..=7).collect(),
                start: 0,
                end: 0,
            }],
            ..Default::default()
        };
        assert_eq!(schedule.active_until(&at), Some(i64::MAX));
    }

    #[test]
    fn process_holds_end_at_timeout_and_never_replace_manual_timer() {
        let clock = Arc::new(AtomicI64::new(monday(10).timestamp()));
        let mut s = session(clock.clone());
        until(&mut s, 11 * 60).unwrap();
        assert_eq!(s.manual_session().unwrap().expires_at, Some(monday(11).timestamp() as f64));
        assert!(until(&mut s, 1440).is_err());
        assert!(hold_app(&mut s, 41, None, false).is_err());
        assert!(hold_app(&mut s, 42, Some(0), true).is_err());
        hold_app(&mut s, 42, Some(10), true).unwrap();
        assert_eq!(s.sessions().len(), 2);
        clock.fetch_add(600, Ordering::Relaxed);
        s.refresh();
        assert_eq!(s.sessions().len(), 1);
        assert!(s.manual_session().is_some());
    }
}
