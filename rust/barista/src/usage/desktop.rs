use super::*;

type Row = (usize, NaiveDate, &'static str, Option<usize>, usize);

#[derive(Default)]
struct DailyIndex {
    sessions: HashMap<(&'static str, String), usize>,
    models: Vec<String>,
    model_ids: HashMap<String, usize>,
    usage: BTreeMap<Row, (Counts, Counts, u64)>,
    activity: BTreeMap<(usize, &'static str), Vec<[i64; 2]>>,
}

impl DailyIndex {
    fn row(&mut self, project: usize, time: i64, agent: &'static str, model: Option<&str>, session: &str) -> &mut (Counts, Counts, u64) {
        let next = self.sessions.len();
        let session = *self.sessions.entry((agent, session.to_owned())).or_insert(next);
        let model = model.map(|name| {
            *self.model_ids.entry(name.to_owned()).or_insert_with(|| {
                self.models.push(name.to_owned());
                self.models.len() - 1
            })
        });
        self.usage.entry((project, local_date(time), agent, model, session)).or_default()
    }

    // Cursor reports a prompt and a stop separately. A conversation counts once
    // even when multiple turns share a day or cross midnight.
    fn cursor(&mut self, records: &[CursorRecord], project: &mut impl FnMut(Option<&str>) -> Option<usize>, now: f64) {
        let mut folders = HashMap::new();
        let mut prompts = HashMap::new();
        for r in records {
            if let Some(path) = r.project.as_deref().filter(|s| !s.is_empty()) {
                folders.entry(&r.conversation).or_insert(path);
            }
            if r.event == "prompt" {
                if let Some(time) = parse_date(&r.ts) {
                    prompts.entry(&r.generation).or_insert((time, r.model.as_deref()));
                }
            }
        }
        let mut counted = HashSet::new();
        for r in records {
            let Some(time) = parse_date(&r.ts).filter(|t| *t <= now) else {
                continue;
            };
            let Some(p) = project(folders.get(&r.conversation).copied()) else {
                continue;
            };
            let second = time.floor() as i64;
            let spans = self.activity.entry((p, "cursor")).or_default();
            spans.push([second, second]);
            if r.event == "stop" && counted.insert(&r.generation) {
                let prompt = prompts.get(&r.generation);
                if let Some(&(start, _)) = prompt {
                    let active = (time - start).clamp(0.0, MAX_TURN_SECONDS);
                    spans.push([start.floor() as i64, start.floor() as i64 + active.floor() as i64]);
                }
                let name = model_name(r.model.as_deref().or(prompt.and_then(|v| v.1)).unwrap_or("unknown"));
                self.row(p, second, "cursor", Some(&name), &r.conversation).2 += 1;
            } else {
                self.row(p, second, "cursor", None, &r.conversation);
            }
        }
    }
}

/// Local desktop data only. Resolve integer project positions against the
/// unredacted all-time period before the host strips paths. Model names live
/// in one replaceable array. Session keys and file names never leave Rust.
pub fn desktop_index(snapshot: &Snapshot, report: &Value, privacy: bool) -> Value {
    let Some(projects) = report["periods"]
        .as_array()
        .and_then(|p| p.iter().find(|p| p["id"] == "all"))
        .and_then(|p| p["projects"].as_array())
    else {
        return Value::Null;
    };
    let positions: HashMap<_, _> = projects.iter().enumerate().map(|(i, p)| (p["project"].as_str(), i)).collect();
    let mut roots = Roots::default();
    let mut project = |path: Option<&str>| positions.get(&roots.project(path).as_deref()).copied();
    let now = report["generatedAt"].as_str().and_then(parse_date).unwrap_or_else(now);
    let today = local_date(now.floor() as i64);
    let mut daily = DailyIndex::default();
    for entry in snapshot.entries.iter().filter(|e| e.hour as f64 <= now) {
        let Some(p) = project(entry.folder.as_deref()) else { continue };
        let Some(&(agent, _)) = AGENTS.iter().find(|(agent, _)| *agent == entry.agent) else {
            continue;
        };
        let row = daily.row(p, entry.hour, agent, Some(&entry.model), &entry.session);
        add(&mut row.0, &entry.counts);
        add(&mut row.1, &entry.fast);
    }
    for activity in &snapshot.activity {
        let Some(p) = project(activity.folder.as_deref()) else { continue };
        let Some(&(agent, _)) = AGENTS.iter().find(|(agent, _)| *agent == activity.agent) else {
            continue;
        };
        daily.activity.entry((p, agent)).or_default().extend_from_slice(&activity.runs);
    }
    daily.cursor(&snapshot.cursor, &mut project, now);
    let prices = prices();
    let rows: Vec<_> = daily
        .usage
        .into_iter()
        .map(|((p, date, agent, model, session), (c, fast, turns))| {
            let estimate = model
                .and_then(|i| prices.price_for(&daily.models[i]))
                .filter(|_| agent != "cursor")
                .map(|price| cost(price, &c, &fast));
            json!([
                p,
                date.to_string(),
                agent,
                model,
                session,
                c[0],
                c[1],
                c[2],
                c[3] + c[4],
                c[5],
                turns,
                estimate
            ])
        })
        .collect();
    let mut runs = Vec::new();
    for ((p, agent), spans) in daily.activity {
        for [mut from, end] in joined(spans) {
            let to = end.min(now.floor() as i64);
            // Retain isolated activity markers so combining agents can bridge a short gap.
            if from == to {
                runs.push(json!([p, local_date(from).to_string(), agent, from, to]));
            }
            while from < to {
                let date = local_date(from);
                let stop = next_midnight(date).filter(|t| *t > from).unwrap_or(to).min(to);
                runs.push(json!([p, date.to_string(), agent, from, stop]));
                from = stop;
            }
        }
    }
    let start = |period: Period| period.start_date(today).map(|d| d.to_string());
    if privacy {
        daily.models.clear();
    }
    json!({"today":today.to_string(),"starts":{"today":start(Period::Today),"week":start(Period::Week),"month":start(Period::Month),"all":null},
        "models":daily.models,"rows":rows,"runs":runs})
}

/// Active seconds per local day across every project and agent, counting overlapping work once.
pub fn active_days(index: &Value) -> BTreeMap<String, u64> {
    let runs = index["runs"].as_array().into_iter().flatten();
    let spans = runs.filter_map(|run| Some([run[3].as_i64()?, run[4].as_i64()?])).collect();
    let mut days = BTreeMap::new();
    for [mut from, to] in joined(spans) {
        while from < to {
            let date = local_date(from);
            let stop = next_midnight(date).filter(|t| *t > from).unwrap_or(to).min(to);
            *days.entry(date.to_string()).or_default() += (stop - from) as u64;
            from = stop;
        }
    }
    days
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn simultaneous_projects_count_once_and_short_gaps_split_at_midnight() {
        let midnight = next_midnight(Local::now().date_naive() - Duration::days(3)).unwrap();
        let index = json!({"runs":[[0,"","codex",midnight-7200,midnight-3600],[1,"","claude",midnight-7200,midnight-3600],
            [0,"","codex",midnight-300,midnight-300],[1,"","claude",midnight+300,midnight+300]]});
        let days = active_days(&index);
        assert_eq!(days[&local_date(midnight - 1).to_string()], 3900);
        assert_eq!(days[&local_date(midnight).to_string()], 300);
    }

    #[test]
    fn desktop_rows_keep_only_local_references_and_split_runs_at_midnight() {
        let midnight = next_midnight(Local::now().date_naive().pred_opt().unwrap() - Duration::days(2)).unwrap();
        let folder = Some("/fixture/private".to_owned());
        let entry = Entry {
            agent: "codex".into(),
            session: "secret-id".into(),
            folder: folder.clone(),
            model: "private-model".into(),
            hour: midnight,
            counts: [1, 2, 3, 4, 5, 1],
            fast: [0; 6],
        };
        let snapshot = Snapshot {
            entries: vec![
                entry.clone(),
                Entry {
                    hour: midnight + 900,
                    ..entry
                },
            ],
            activity: vec![Activity {
                agent: "codex".into(),
                folder,
                runs: vec![[midnight - 20, midnight + 40]],
            }],
            cursor: vec![
                CursorRecord {
                    conversation: "hidden".into(),
                    event: "prompt".into(),
                    ts: format_date(midnight as f64),
                    ..Default::default()
                },
                CursorRecord {
                    conversation: "hidden".into(),
                    event: "stop".into(),
                    ts: format_date(midnight as f64 + 10.0),
                    ..Default::default()
                },
            ],
            ..Default::default()
        };
        let report = build(&snapshot, &[Period::All]);
        let index = desktop_index(&snapshot, &report, false);
        assert_eq!(index["rows"][0][0], 0);
        assert_eq!(index["rows"][0][5], 2);
        assert_eq!(index["rows"][0][8], 18);
        assert_eq!(index["rows"][0][9], 2);
        assert_eq!(index["rows"][2][10], 1);
        assert_eq!(index["runs"].as_array().unwrap().len(), 3);
        assert_eq!(index["runs"][0][4], midnight);
        assert!(index["models"].to_string().contains("private-model"));
        let private = desktop_index(&snapshot, &report, true).to_string();
        for secret in ["hidden", "private", "fixture", "secret-id"] {
            assert!(!private.contains(secret));
        }
    }

    #[test]
    fn daily_rows_price_fast_mode_like_the_report() {
        let entry = Entry {
            agent: "claude".into(),
            session: "s".into(),
            folder: Some("/fixture/app".into()),
            model: "claude-opus-5-6".into(),
            hour: now() as i64 - 60,
            counts: [1_000_000, 0, 0, 0, 0, 2],
            fast: [500_000, 0, 0, 0, 0, 1],
        };
        let snapshot = Snapshot {
            entries: vec![entry],
            ..Default::default()
        };
        let report = build(&snapshot, &[Period::All]);
        let index = desktop_index(&snapshot, &report, false);
        let total = report["periods"][0]["projects"][0]["estimatedCost"].as_f64().unwrap();
        assert!(total > 0.0 && (index["rows"][0][11].as_f64().unwrap() - total).abs() < 1e-9);
    }
}
