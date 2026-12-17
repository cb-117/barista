#!/usr/bin/env python3
"""Check `barista usage` and the Cursor hooks against the shared fixture (see docs/USAGE.md).

    python3 Tests/usage_check.py --bin-dir .build/debug          # Swift (macOS)
    python3 Tests/usage_check.py --bin-dir rust/target/debug     # Rust (any OS)
"""
import argparse
import datetime
import glob
import time
import json
import os
import re
import shlex
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / 'Tests' / 'fixtures' / 'usage'
parser = argparse.ArgumentParser()
parser.add_argument('--bin-dir', type=Path, required=True)
options = parser.parse_args()
cli = str(options.bin_dir.resolve() / ('barista.exe' if os.name == 'nt' else 'barista'))
expected = json.loads((FIXTURE / 'expected.json').read_text())


def run(home, data, *args, stdin=None, ok=True, tz=None, extra=None):
    env = {**os.environ, 'HOME': str(home), 'USERPROFILE': str(home), 'CFFIXED_USER_HOME': str(home),
           'BARISTA_DATA_DIR': str(data)}
    # Explicit locations work on every OS (Windows finds the home folder without HOME).
    env['CLAUDE_CONFIG_DIR'] = str(home / '.claude')
    env['CODEX_HOME'] = str(home / '.codex')
    env['COPILOT_HOME'] = str(home / '.copilot')
    env['GROK_HOME'] = str(home / '.grok')
    env.pop('XDG_DATA_HOME', None)
    env['BARISTA_CLAUDE_APP_DIR'] = str(Path(data) / 'claude-app')
    if tz:
        env['TZ'] = tz
    env.update(extra or {})
    result = subprocess.run([cli, *args], input=stdin, capture_output=True, text=True, timeout=60, env=env)
    assert (result.returncode == 0) == ok, (args, result)
    return result


def report(home, data, period='all'):
    reply = json.loads(run(home, data, 'usage', '--period', period, '--json').stdout)
    assert [p['id'] for p in reply['periods']] == [period], reply
    assert 'estimate' in reply['estimateNote'].lower()
    assert [l['agent'] for l in reply['limits']] == ['claude', 'codex', 'cursor'], reply['limits']
    return reply


def usage(home, data, period='all', tz=None):
    if tz:
        reply = json.loads(run(home, data, 'usage', '--period', period, '--json', tz=tz).stdout)
        return reply['periods'][0]
    return report(home, data, period)['periods'][0]


def installed_statusline(home, data, settings, stdin):
    """Runs the status line command exactly as Claude Code would, from the settings file."""
    command = shlex.split(json.loads(Path(settings).read_text())['statusLine']['command'])
    assert Path(command[0]).name.startswith('barista') and command[1] == 'statusline', command
    return run(home, data, *command[1:], stdin=stdin).stdout.strip()


def close(a, b):
    return a is None and b is None or (a is not None and b is not None and abs(a - b) < 1e-9)


def same_path(a, b):
    return os.path.normcase(os.path.normpath(a)) == os.path.normcase(os.path.normpath(b))


def check_projects(period, want, root):
    assert period['activeSeconds'] == want['activeSeconds'], period['activeSeconds']
    got = period['projects']
    assert [p['name'] for p in got] == [p['name'] for p in want['projects']], [(p['name'], p['project']) for p in got]
    for project, spec in zip(got, want['projects']):
        if spec['path'] is None:
            assert project['project'] is None, project
        else:
            assert same_path(project['project'], str(root / spec['path'])), (project['project'], spec['path'])
        for key, value in spec.items():
            if key in ('name', 'path'):
                continue
            if key == 'agents':
                assert [a['agent'] for a in project['agents']] == [a['agent'] for a in value], (project['name'], project['agents'])
                for agent, fields in zip(project['agents'], value):
                    for field, number in fields.items():
                        assert close(agent[field], number) if field == 'estimatedCost' else agent[field] == number, (project['name'], agent, field)
            elif key == 'models':
                assert [[m['agent'], m['model']] for m in project['models']] == value, (project['name'], project['models'])
            elif key == 'days':
                assert len(project['days']) == len(value), (project['name'], project['days'])
                for day, fields in zip(project['days'], value):
                    for field, number in fields.items():
                        assert close(day[field], number) if field == 'estimatedCost' else day[field] == number, (project['name'], day, field)
            elif key == 'estimatedCost':
                assert close(project[key], value), (project['name'], key, project[key], value)
            else:
                assert project[key] == value, (project['name'], key, project[key], value)


def check(period, want):
    assert period['totalTokens'] == want['totalTokens'], period['totalTokens']
    assert close(period['estimatedCost'], want['estimatedCost']), period['estimatedCost']
    agents = period['agents']
    assert [a['agent'] for a in agents] == ['claude', 'codex', 'cursor'], agents
    for agent in agents:
        spec = want['agents'][agent['agent']]
        for key, value in spec.items():
            if key == 'models':
                assert [m['model'] for m in agent['models']] == [m['model'] for m in value], (agent['agent'], agent['models'])
                for got, model in zip(agent['models'], value):
                    for field, number in model.items():
                        assert close(got[field], number) if field == 'estimatedCost' else got[field] == number, (agent['agent'], got, field)
            elif key == 'estimatedCost':
                assert close(agent[key], value), (agent['agent'], key, agent[key], value)
            else:
                assert agent[key] == value, (agent['agent'], key, agent[key], value)


with tempfile.TemporaryDirectory(prefix='barista-usage-') as temporary:
    temporary = Path(temporary)
    home, data = temporary / 'home', temporary / 'data'
    shutil.copytree(FIXTURE / 'home', home)
    shutil.copytree(FIXTURE / 'data', data)
    # Project folders: alpha is a Git repository, alpha-wt a linked worktree of it, beta a plain folder.
    root = temporary / 'work'
    (root / 'alpha' / '.git' / 'worktrees' / 'wt').mkdir(parents=True)
    (root / 'alpha' / 'src').mkdir()
    (root / 'alpha-wt').mkdir()
    (root / 'alpha-wt' / '.git').write_text('gitdir: ../alpha/.git/worktrees/wt\n')  # Relative, as some tools write it.
    (root / 'beta').mkdir()
    for path in [*home.rglob('*.jsonl'), *data.rglob('*.jsonl')]:
        path.write_text(path.read_text().replace('__ROOT__', json.dumps(str(root))[1:-1]))

    check(usage(home, data), expected)
    cache, = data.glob('usage-cache*.json')
    os.utime(cache, (1_700_000_000, 1_700_000_000))
    before_mtime = cache.stat().st_mtime_ns
    check(usage(home, data), expected)
    assert cache.stat().st_mtime_ns == before_mtime, 'a scan without new records must not rewrite the cache'
    print('PASS fixture totals: dedupe, cache writes by TTL, subagents, Codex deltas, unpriced models, Cursor turns', flush=True)

    utc = usage(home, data, 'all', tz='UTC')
    check(utc, expected)
    check_projects(utc, expected, root)
    text = run(home, data, 'usage', '--period', 'all', tz='UTC').stdout
    projects_block = text[text.index('Projects'):]
    assert 'alpha' in projects_block and 'gamma' in projects_block and 'Unknown' in projects_block, text
    assert '19m active' in projects_block, projects_block
    # Days follow local midnight. At UTC+14, alpha's 09:59-10:10 UTC run crosses midnight: 60 seconds
    # on Oct 30, the rest on Oct 31, where every token is (its first bucket starts at 00:00 local).
    # (Windows ignores TZ and uses the system time zone, so this runs on macOS and Linux.)
    if os.name != 'nt':
        kiritimati = usage(home, data, 'all', tz='Pacific/Kiritimati')
        alpha = next(p for p in kiritimati['projects'] if p['name'] == 'alpha')
        assert [(d['date'], d['activeSeconds'], d['totalTokens']) for d in alpha['days']] == [
            ('2026-10-30', 60, 0), ('2026-10-31', 1085, 6745)], alpha['days']
    print('PASS projects: Git roots, worktrees, active time joined across files and agents, sessions, models, days', flush=True)

    out = temporary / 'report.html'
    reply = json.loads(run(home, data, 'report', '--no-open', '--output', str(out), '--period', 'month', '--json').stdout)
    assert reply == {'opened': False, 'path': str(out)} or (reply['opened'] is False and same_path(reply['path'], str(out))), reply
    page = out.read_text()
    assert page.count('/*BARISTA_REPORT_DATA*/') == 0 and '<html' in page.lower(), 'the template was filled in'
    start = page.index('let DATA = ') + len('let DATA = ')
    embedded = json.JSONDecoder().raw_decode(page[start:])[0]
    assert embedded['initialPeriod'] == 'month', embedded.get('initialPeriod')
    assert [p['id'] for p in embedded['periods']] == ['today', 'week', 'month', 'all'], [p['id'] for p in embedded['periods']]
    assert not re.search(r'(src|href|action)\s*=\s*["\']?\s*(https?:)?//', page, re.I) and '@import' not in page \
        and 'url(' not in page and 'fetch(' not in page, 'the report loads nothing from the network'
    assert 'Wrote ' in run(home, data, 'report', '--no-open', '--output', str(out)).stdout
    print('PASS report: self-contained HTML with every period, initial period, JSON reply', flush=True)

    limits = report(home, data)['limits']
    claude, codex, cursor = limits
    assert not claude['available'] and claude['windows'] == [] and claude['observedAt'] is None, claude
    assert not cursor['available'] and cursor['windows'] == [], cursor
    assert codex['available'] and codex['source'] == 'Codex' and codex['plan'] == 'prolite', codex
    assert codex['credits'] == {'balance': '75000.0000000000', 'unlimited': False}, codex
    assert codex['observedAt'].startswith('2026-10-30T12:08:00'), codex
    windows = {w['id']: w for w in codex['windows']}
    assert windows['primary']['label'] == 'Weekly' and windows['primary']['usedPercent'] == 6 and not windows['primary']['reset'], windows
    assert windows['primary']['windowMinutes'] == 10080 and windows['primary']['resetsAt'].startswith('2100-01-01'), windows
    assert windows['secondary']['label'] == '5-hour' and windows['secondary']['usedPercent'] == 0 and windows['secondary']['reset'], windows
    text = run(home, data, 'usage', '--period', 'all').stdout
    assert 'Limits' in text and 'ChatGPT plan' in text and 'Weekly 6%' in text, text

    status = {'model': {'id': 'claude-opus-5-5', 'display_name': 'Opus'}, 'session_id': 's',
              'rate_limits': {'five_hour': {'used_percentage': 23.5, 'resets_at': 4102444800},
                              'seven_day': {'used_percentage': 41.2, 'resets_at': 946684800}}}
    line = run(home, data, 'statusline', stdin=json.dumps(status)).stdout.strip()
    assert line == 'Opus · 5h 24%', line
    claude = report(home, data)['limits'][0]
    assert claude['available'] and claude['source'] == 'Claude Code' and claude['name'] == 'Claude plan', claude
    windows = {w['id']: w for w in claude['windows']}
    assert windows['five_hour']['usedPercent'] == 23.5 and windows['five_hour']['label'] == '5-hour' and not windows['five_hour']['reset'], windows
    assert windows['seven_day']['usedPercent'] == 0 and windows['seven_day']['reset'] and windows['seven_day']['label'] == 'Weekly', windows
    # A reply without limits keeps the last ones; nothing on stdin still prints something harmless.
    assert run(home, data, 'statusline', stdin=json.dumps({'model': {'display_name': 'Opus'}})).stdout.strip() == 'Opus'
    run(home, data, 'statusline', stdin='not json')
    assert report(home, data)['limits'][0]['source'] == 'Claude Code'
    # The Claude desktop app's newer snapshot wins (no reset times).
    app = data / 'claude-app'
    app.mkdir()
    (app / 'plan-usage-history.json').write_text(json.dumps({'version': 2, 'samples': [
        {'t': 1000, 'org': 'o', 'u': {'fh': 99, 'sd': 99}},
        {'t': 4102444800000, 'org': 'o', 'u': {'fh': 5, 'sd': 27}}]}))
    claude = report(home, data)['limits'][0]
    windows = {w['id']: w for w in claude['windows']}
    assert claude['source'] == 'Claude app' and windows['five_hour']['usedPercent'] == 5 and windows['seven_day']['usedPercent'] == 27, claude
    assert windows['five_hour']['resetsAt'] is None and not windows['five_hour']['reset'], windows
    (app / 'plan-usage-history.json').write_text('{broken')
    assert report(home, data)['limits'][0]['source'] == 'Claude Code', 'an unreadable app file is ignored'
    (app / 'plan-usage-history.json').write_text(json.dumps({'samples': [{'t': int((time.time() - 7200) * 1000), 'u': {'fh': 99, 'sd': 99}}]}))
    stale_home, stale_data = temporary / 'stale-home', temporary / 'stale-data'
    stale_home.mkdir(); (stale_data / 'claude-app').mkdir(parents=True)
    shutil.copy(app / 'plan-usage-history.json', stale_data / 'claude-app' / 'plan-usage-history.json')
    assert not report(stale_home, stale_data)['limits'][0]['available'], 'a Claude app snapshot older than an hour is ignored'

    # Refresh reads only the limits provided by Claude Code, without a subscription token.
    reply = json.loads(run(home, data, 'limits', 'refresh', '--json').stdout)
    assert reply['ok'] and 'Claude Code' in reply['message'], reply
    assert not (data / 'claude-account-limits.json').exists()
    print('PASS limits: Codex windows, Claude status line, reset windows and stale app fallback', flush=True)

    # Pace: where even use would put each window, the projection at its reset, and when it runs out.
    def claude_windows(used5, left5, used7, left7):
        start = time.time()
        status = {'model': {'display_name': 'Opus'}, 'rate_limits': {
            'five_hour': {'used_percentage': used5, 'resets_at': int(start + left5)},
            'seven_day': {'used_percentage': used7, 'resets_at': int(start + left7)}}}
        line = run(home, data, 'statusline', stdin=json.dumps(status)).stdout.strip()
        reply = report(home, data)
        return start, line, reply['limits'], {w['id']: w for w in reply['limits'][0]['windows']}
    def near(value, want, slack):
        return value is not None and abs(value - want) <= slack
    def seconds(iso):
        return datetime.datetime.fromisoformat(iso.replace('Z', '+00:00')).timestamp()
    pace_keys = ('elapsedPercent', 'projectedPercent', 'limitAt', 'pace')
    # Half of the 5-hour window gone with 60% used: on course for 120%, out in 100 minutes.
    start, line, limits, windows = claude_windows(60, 9000, 10, 6 * 86400)
    assert line == 'Opus · 5h 60% · 7d 10%', line
    assert limits[0]['source'] == 'Claude Code', limits[0]
    five, seven = windows['five_hour'], windows['seven_day']
    assert near(five['elapsedPercent'], 50, 0.2) and near(five['projectedPercent'], 120, 0.6) and five['pace'] == 'over', five
    assert five['limitAt'] and near(seconds(five['limitAt']) - start, 6000, 20), five
    # A day into the week with 10% used: on course for 70%, so it lasts.
    assert near(seven['elapsedPercent'], 14.3, 0.2) and near(seven['projectedPercent'], 70, 0.6), seven
    assert seven['pace'] == 'ok' and seven['limitAt'] is None, seven
    text = run(home, data, 'usage').stdout
    assert 'runs out' in text and 'on pace for 70%' in text, text
    # Windows that reset far in the future (more than a window away) have no pace; the fields stay, as null.
    for window in limits[1]['windows']:
        assert all(key in window and window[key] is None for key in pace_keys), window
    # Too early in a window (under 8% gone), or under 1% used, to trust the rate.
    start, line, limits, windows = claude_windows(5, 17700, 0.5, 6 * 86400)
    five, seven = windows['five_hour'], windows['seven_day']
    assert near(five['elapsedPercent'], 1.7, 0.2) and all(five[key] is None for key in pace_keys[1:]), five
    assert near(seven['elapsedPercent'], 14.3, 0.2) and all(seven[key] is None for key in pace_keys[1:]), seven
    # Used up: over, with nothing left to run out.
    start, line, limits, windows = claude_windows(100, 9000, 10, 6 * 86400)
    five = windows['five_hour']
    assert five['pace'] == 'over' and near(five['projectedPercent'], 200, 1) and five['limitAt'] is None, five
    print('PASS pace: elapsed, projected, and run-out time; none too early in a window or far from a reset', flush=True)

    # The Claude plan's name, from the profile Claude Code keeps (no network).
    profile = home / '.claude' / '.claude.json'
    def plan_for(account):
        profile.write_text(account if isinstance(account, str) else json.dumps({'numStartups': 3, 'oauthAccount': account}))
        return report(home, data)['limits'][0]['plan']
    assert report(home, data)['limits'][0]['plan'] is None, 'no profile, no plan name'
    assert plan_for({'organizationType': 'claude_max', 'userRateLimitTier': 'default_claude_max_5x', 'emailAddress': 'a@b.c'}) == 'Max 5x'
    assert plan_for({'organizationType': 'claude_max', 'organizationRateLimitTier': 'default_claude_max_20x'}) == 'Max 20x'
    assert plan_for({'organizationType': 'claude_max', 'userRateLimitTier': 'default_claude_ai'}) == 'Max'
    assert plan_for({'organizationType': 'claude_team', 'userRateLimitTier': 'default_claude_max_5x'}) == 'Team'
    assert plan_for({'organizationType': 'claude_enterprise'}) == 'Enterprise'
    assert plan_for({'organizationType': 'claude_pro'}) == 'Pro'
    assert plan_for({'organizationType': 'something', 'organizationRateLimitTier': 'default_raven'}) is None
    assert plan_for('{broken') is None and plan_for({}) is None
    profile.unlink()
    print('PASS Claude plan name: from the local profile, by organization type and rate-limit tier', flush=True)

    # A synthetic provider exercises the documented stdio protocol, with no account or network.
    if os.name != 'nt':
        tools = temporary / 'provider'
        tools.mkdir()
        provider = tools / 'codex'
        provider.write_text("""#!/usr/bin/env python3
import json, sys, os
assert 'app-server' in sys.argv
assert os.environ['CODEX_HOME'].endswith('codex-profile')
for line in sys.stdin:
    request = json.loads(line)
    if 'id' not in request: continue
    result = {}
    if request['method'] == 'account/rateLimits/read':
        result = {'rateLimits': {'primary': {'usedPercent': 31, 'windowDurationMins': 300, 'resetsAt': 4102444800},
                                 'planType': 'plus', 'account': 'private-test-marker'}}
    print(json.dumps({'id': request['id'], 'result': result}), flush=True)
""")
        provider.chmod(0o700)
        provider_env = {'PATH': str(tools) + os.pathsep + os.environ['PATH']}
        refreshed = run(home, data, 'limits', 'refresh', '--agent', 'codex', '--json', extra=provider_env)
        assert json.loads(refreshed.stdout)['ok']
        saved_path = data / 'codex-account-limits.json'
        assert 'private-test-marker' not in saved_path.read_text()
        codex = report(home, data)['limits'][1]
        assert codex['source'] == 'ChatGPT account' and codex['windows'][0]['usedPercent'] == 31, codex
        provider.write_text('#!/bin/sh\nexit 1\n')
        run(home, data, 'limits', 'refresh', '--agent', 'codex', '--json', extra=provider_env, ok=False)
        assert report(home, data)['limits'][1]['source'] == 'ChatGPT account'
        isolated = json.loads(saved_path.read_text())
        isolated['observedAt'] = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=30)).strftime('%Y-%m-%dT%H:%M:%SZ')
        saved_path.write_text(json.dumps(isolated))
        assert report(home, data)['limits'][1]['source'] == 'ChatGPT account'
        isolated['observedAt'] = '2000-01-01T00:00:00Z'
        saved_path.write_text(json.dumps(isolated))
        assert not report(home, data)['limits'][1]['available']
        saved_path.unlink()
        assert report(home, data)['limits'][1]['source'] == 'Codex'
        print('PASS isolated app server, data minimization, refresh failure and log fallback', flush=True)

    # The partial last line is finished later: it counts once, on the next run.
    claude_log = home / '.claude' / 'projects' / '-tmp-proj' / 'claude-s2.jsonl'
    with claude_log.open('a') as handle:
        handle.write('\n')
    grown = usage(home, data)
    claude = grown['agents'][0]
    assert claude['requests'] == 5 and claude['inputTokens'] == 36 + 999999, claude
    # Appending to a log is picked up incrementally.
    codex_log = next((home / '.codex' / 'sessions').rglob('*.jsonl'))
    with codex_log.open('a') as handle:
        handle.write(json.dumps({'timestamp': '2026-10-30T12:09:00Z', 'type': 'event_msg', 'payload': {'type': 'token_count', 'info': {
            'total_token_usage': {'input_tokens': 3600, 'cached_input_tokens': 2400, 'output_tokens': 170, 'reasoning_output_tokens': 30, 'total_tokens': 3770}}}}) + '\n')
    codex = usage(home, data)['agents'][1]
    assert codex['requests'] == 4 and codex['inputTokens'] == 1200 and codex['outputTokens'] == 170, codex
    # Archiving a Codex conversation moves its log; it must not count twice.
    archived = home / '.codex' / 'archived_sessions' / codex_log.name
    archived.parent.mkdir(parents=True)
    codex_log.rename(archived)
    moved = usage(home, data)['agents'][1]
    assert moved['requests'] == 4 and moved['inputTokens'] == 1200 and moved['totalTokens'] == codex['totalTokens'], moved
    codex_log = archived
    # An emptied log takes back what it contributed.
    subagent = home / '.claude' / 'projects' / '-tmp-proj' / 'claude-s1' / 'subagents' / 'agent-1.jsonl'
    subagent.write_text('')
    claude = usage(home, data)['agents'][0]
    assert claude['requests'] == 4 and claude['outputTokens'] == 351 - 200 + 999999, claude
    # A rewritten (shorter) log is re-read from the start, replacing what it contributed.
    # Here it keeps only its first line, a prompt with no tokens.
    claude_log.write_text(claude_log.read_text().splitlines()[0] + '\n')
    claude = usage(home, data)['agents'][0]
    assert claude['requests'] == 2 and claude['unpricedTokens'] == 0 and claude['sessions'] == 1, claude
    # Deleted logs keep their history.
    shutil.rmtree(home / '.codex')
    assert usage(home, data)['agents'][1]['requests'] == 4
    print('PASS incremental reads: partial lines, appends, archived Codex logs, emptied and rewritten logs, deleted logs keep history', flush=True)

    # A record can span many read buffers. A following record counts only once its newline arrives.
    long_dir = temporary / 'long-home' / '.claude' / 'projects' / 'example'
    long_dir.mkdir(parents=True)
    long_log = long_dir / 'large.jsonl'
    example = {'type': 'assistant', 'timestamp': '2026-10-30T12:00:00Z', 'message': {
        'model': 'test', 'usage': {'input_tokens': 7}}, 'content': 'x' * 262144}
    line = json.dumps(example).encode()
    long_log.write_bytes(b'\r\n' + line + b'\r\n' + line)
    def long_tokens():
        return usage(temporary / 'long-home', temporary / 'long-data')['totalTokens']
    assert long_tokens() == 7
    with long_log.open('ab') as handle:
        handle.write(b'\n')
    assert long_tokens() == 14 and long_tokens() == 14

    # Period edges use real request times: 00:15 today in a half-hour time zone counts as today.
    zone_home, zone_data = temporary / 'zone-home', temporary / 'zone-data'
    project = zone_home / '.claude' / 'projects' / 'p'
    project.mkdir(parents=True)
    kolkata = datetime.timezone(datetime.timedelta(hours=5, minutes=30))
    now = datetime.datetime.now(kolkata)
    early = now.replace(hour=0, minute=15, second=0, microsecond=0)
    future = now + datetime.timedelta(days=2)
    def entry(when, message):
        stamp = when.astimezone(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000Z')
        return json.dumps({'type': 'assistant', 'timestamp': stamp, 'sessionId': 'z', 'requestId': message,
                           'message': {'id': message, 'model': 'claude-opus-5-5', 'usage': {'input_tokens': 100, 'output_tokens': 0}}}) + '\n'
    # Windows ignores TZ (it uses the system time zone), so there only "nothing after now" is checked;
    # otherwise the result would depend on whether it's the same date in Kolkata and on the runner.
    counts_early = os.name != 'nt' and early <= now
    lines = (entry(early, 'm1') if counts_early else '') + entry(future, 'm2')
    (project / 's.jsonl').write_text(lines)
    today = usage(zone_home, zone_data, 'today', tz='Asia/Kolkata')['agents'][0]
    assert today['inputTokens'] == (100 if counts_early else 0), ('a request at 00:15 local time is today; future ones are not', today)
    print('PASS periods: exact boundaries in half-hour time zones, nothing after now', flush=True)

    # Periods: requests from the fixture's past dates are outside today; a fresh one is inside.
    empty = temporary / 'empty-home'
    empty.mkdir()
    fresh = temporary / 'fresh-data'
    run(empty, fresh, 'hook', '--agent', 'cursor', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch',
        stdin=json.dumps({'hook_event_name': 'beforeSubmitPrompt', 'conversation_id': 'conv-1', 'generation_id': 'gen-1',
                          'model': 'gpt-6.1-sol', 'workspace_roots': ['/tmp/proj']}))
    stop = run(empty, fresh, 'hook', '--agent', 'cursor', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch',
               stdin=json.dumps({'hook_event_name': 'stop', 'conversation_id': 'conv-1', 'generation_id': 'gen-1', 'status': 'completed'}))
    assert json.loads(stop.stdout) == {}, stop.stdout
    records = [json.loads(line) for line in (fresh / 'cursor-usage.jsonl').read_text().splitlines()]
    assert [r['event'] for r in records] == ['prompt', 'stop'] and records[0]['model'] == 'gpt-6.1-sol', records
    assert records[0]['project'] == '/tmp/proj' and 'project' not in records[1], records
    assert records[1]['status'] == 'completed' and records[1]['generation'] == 'gen-1'
    today = usage(empty, fresh, 'today')
    assert today['agents'][2]['turns'] == 1 and today['agents'][2]['sessions'] == 1, today
    assert usage(empty, fresh, 'week')['agents'][2]['turns'] == 1
    assert usage(empty, fresh, 'month')['agents'][2]['turns'] == 1
    run(empty, fresh, 'hook', '--agent', 'cursor', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch',
        stdin=json.dumps({'hook_event_name': 'stop', 'conversation_id': 'conv-9', 'generation_id': 'gen-9', 'model': 'gpt-5.5[1m]', 'status': 'completed'}))
    models = [m['model'] for m in usage(empty, fresh, 'today')['agents'][2]['models']]
    assert 'gpt-5.5' in models and 'gpt-5.5[1m]' not in models, models
    prompt = run(empty, fresh, 'hook', '--agent', 'cursor', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch',
                 stdin=json.dumps({'hook_event_name': 'beforeSubmitPrompt', 'conversation_id': 'conv-2', 'generation_id': 'gen-2'}))
    assert json.loads(prompt.stdout) == {'continue': True}, prompt.stdout
    assert json.loads(run(empty, fresh, 'hook', '--agent', 'cursor', '--no-launch', stdin='not json').stdout) == {}
    default = json.loads(run(empty, fresh, 'usage', '--json').stdout)
    assert [p['id'] for p in default['periods']] == ['today', 'week', 'month'], default
    text = run(empty, fresh, 'usage').stdout
    assert 'Cursor' in text and 'estimate' in text.lower(), text
    # Project names are data: the report page must never let one close its script.
    run(empty, fresh, 'hook', '--agent', 'cursor', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch',
        stdin=json.dumps({'hook_event_name': 'beforeSubmitPrompt', 'conversation_id': 'conv-x', 'generation_id': 'gen-x',
                          'workspace_roots': ['/nowhere/x</script><img src=x onerror=alert(1)>&b']}))
    hostile = temporary / 'hostile.html'
    run(empty, fresh, 'report', '--no-open', '--output', str(hostile))
    page = hostile.read_text()
    assert '</script><img' not in page and '<img src=x' not in page, 'project names are escaped in the report'
    names = [p['name'] for p in usage(empty, fresh, 'today')['projects']]
    assert 'script><img src=x onerror=alert(1)>&b' in names, names
    print('PASS Cursor hooks: prompt/stop records with project, JSON replies, periods; default and text output; report escaping', flush=True)

    settings = temporary / 'cursor' / 'hooks.json'
    settings.parent.mkdir()
    settings.write_text(json.dumps({'version': 1, 'hooks': {'stop': [{'command': './hooks/audit.sh'}]}}))
    def hooks_cmd(*args):
        return run(empty, fresh, 'hooks', *args, '--agent', 'cursor', '--settings', str(settings)).stdout
    assert hooks_cmd('status').startswith('Not connected')
    hooks_cmd('install'); hooks_cmd('install')
    config = json.loads(settings.read_text())
    assert config['version'] == 1
    for event in ['beforeSubmitPrompt', 'postToolUse', 'afterAgentResponse', 'stop', 'sessionEnd']:
        ours = [h for h in config['hooks'][event] if h['command'].endswith(' hook --agent cursor')]
        assert len(ours) == 1 and ours[0]['timeout'] == 10, (event, config)
    assert {'command': './hooks/audit.sh'} in config['hooks']['stop']
    assert hooks_cmd('status').startswith('Connected')
    hooks_cmd('uninstall')
    assert json.loads(settings.read_text()) == {'version': 1, 'hooks': {'stop': [{'command': './hooks/audit.sh'}]}}
    settings.unlink(); hooks_cmd('install'); hooks_cmd('uninstall')
    assert not settings.exists(), 'a hooks.json that held only Barista hooks is removed'
    claude_settings = temporary / 'claude-settings.json'
    original = {'theme': 'dark', 'statusLine': {'type': 'command', 'command': 'echo hi', 'padding': 1}}
    claude_settings.write_text(json.dumps(original))
    def statusline_cmd(*args):
        return run(empty, fresh, 'statusline', *args, '--settings', str(claude_settings)).stdout
    statusline_cmd('install'); statusline_cmd('install')
    installed = json.loads(claude_settings.read_text())
    assert installed['theme'] == 'dark' and ' statusline --chain ' in installed['statusLine']['command'], installed
    assert installed['statusLine']['type'] == 'command'
    assert statusline_cmd('status').startswith('Connected (in front of your own status line)')
    assert installed_statusline(empty, fresh, claude_settings, json.dumps(status)) == 'hi', 'your own status line keeps working'
    # A second settings file (another profile) must not disturb the first one's saved status line.
    other = temporary / 'other-settings.json'
    other.write_text(json.dumps({'theme': 'light'}))
    run(empty, fresh, 'statusline', 'install', '--settings', str(other))
    assert installed_statusline(empty, fresh, other, json.dumps(status)) == 'Opus · 5h 24%'
    assert installed_statusline(empty, fresh, claude_settings, json.dumps(status)) == 'hi', 'installing elsewhere keeps the first backup'
    run(empty, fresh, 'statusline', 'uninstall', '--settings', str(other))
    assert json.loads(other.read_text()) == {'theme': 'light'}
    statusline_cmd('uninstall')
    assert json.loads(claude_settings.read_text()) == original, 'uninstall restores your status line'
    # If Barista's saved copy disappears, uninstalling refuses rather than dropping your status line.
    statusline_cmd('install')
    for backup in glob.glob(str(fresh / 'statusline-chain*')):
        os.remove(backup)
    run(empty, fresh, 'statusline', 'uninstall', '--settings', str(claude_settings), ok=False)
    assert json.loads(claude_settings.read_text())['statusLine']['command'].split()[-1] != 'echo', 'settings left unchanged'
    claude_settings.write_text(json.dumps(original))
    claude_settings.write_text(json.dumps({'theme': 'dark'}))
    statusline_cmd('install')
    assert statusline_cmd('status').startswith('Connected')
    assert installed_statusline(empty, fresh, claude_settings, json.dumps(status)) == 'Opus · 5h 24%'
    statusline_cmd('uninstall')
    assert json.loads(claude_settings.read_text()) == {'theme': 'dark'} and statusline_cmd('status').startswith('Not connected')
    print('PASS status line installer: chains your own status line per settings file, restores it, refuses without its backup, clean uninstall', flush=True)

    # Hooks a 0.0.7 install wrote (no Codex labels) still count as connected.
    codex_file = temporary / 'codex-hooks.json'
    run(empty, fresh, 'hooks', 'install', '--agent', 'codex', '--settings', str(codex_file))
    legacy = json.loads(codex_file.read_text())
    legacy.pop('description', None)
    for groups in legacy['hooks'].values():
        for group in groups:
            for hook in group['hooks']:
                hook.pop('statusMessage', None)
    codex_file.write_text(json.dumps(legacy))
    assert run(empty, fresh, 'hooks', 'status', '--agent', 'codex', '--settings', str(codex_file)).stdout.startswith('Connected'), 'unlabeled 0.0.7 hooks are not "needs repair"'
    print('PASS compatibility: unlabeled 0.0.7 Codex hooks still report connected', flush=True)

    if os.name == 'nt':
        print('PASS Cursor hook installer: preserves other hooks, idempotent, clean uninstall (setup check skipped on Windows)', flush=True)
        print('All usage checks passed.', flush=True)
        raise SystemExit(0)
    (empty / '.cursor').mkdir()
    (empty / '.grok').mkdir(exist_ok=True)
    setup = run(empty, fresh, 'setup', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch', ok=False)
    assert 'Connected Grok Build' in setup.stdout and 'Connected Cursor' not in setup.stdout, setup
    assert (empty / '.grok' / 'hooks' / 'barista.json').exists()
    assert not (empty / '.cursor' / 'hooks.json').exists()
    print('PASS Cursor hook installer: preserves other hooks, idempotent, clean uninstall, setup connects Grok Build and skips legacy Cursor', flush=True)
    print('All usage checks passed.', flush=True)
