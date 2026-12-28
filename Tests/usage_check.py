#!/usr/bin/env python3
"""Check `barista usage` and the Cursor hooks against the shared fixture (see docs/USAGE.md).

    python3 Tests/usage_check.py --bin-dir .build/debug          # Swift (macOS)
    python3 Tests/usage_check.py --bin-dir rust/target/debug     # Rust (any OS)
"""
import argparse
import datetime
import glob
import http.server
import threading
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
    # A real Grok Build install must not change what these homes connect.
    env['PATH'] = os.pathsep.join(p for p in env['PATH'].split(os.pathsep)
                                  if not any((Path(p) / name).exists() for name in ('grok', 'cursor-agent')))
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


def check_fast_mode():
    """Fast mode, OpenAI cache writes, and upgrading a cache written before Barista knew either."""
    with tempfile.TemporaryDirectory(prefix='barista-fast-') as temporary:
        home, data = Path(temporary) / 'home', Path(temporary) / 'data'
        sessions, projects = home / '.codex' / 'sessions', home / '.claude' / 'projects' / 'p'
        for folder in (sessions, projects, data):
            folder.mkdir(parents=True)

        def event(kind, **payload):
            return {'timestamp': '2026-12-01T12:00:00Z', 'type': 'event_msg', 'payload': {'type': kind, **payload}}

        def tier(name):
            return event('thread_settings_applied', thread_settings={'service_tier': name})

        def tokens(fresh, cached, written, output):
            total = {'input_tokens': fresh + cached + written, 'cached_input_tokens': cached, 'cache_write_input_tokens': written,
                     'output_tokens': output, 'total_tokens': fresh + cached + written + output}
            return event('token_count', info={'total_token_usage': total})

        def write(path, *lines):
            path.write_text(''.join(json.dumps(line) + '\n' for line in lines))

        def codex_lines(session):
            return [{'timestamp': '2026-12-01T12:00:00Z', 'type': 'session_meta', 'payload': {'id': session}},
                    {'timestamp': '2026-12-01T12:00:00Z', 'type': 'turn_context', 'payload': {'model': 'gpt-6.3-astra'}},
                    tokens(1000, 0, 0, 100),                      # Standard: $0.012
                    tier('priority'), tokens(2000, 1000, 500, 200),  # Fast: 1000 in, 1000 cached, 500 written, 100 out: $0.0174 x 2
                    tier(None), tokens(3000, 1000, 500, 300)]     # Standard again: $0.012

        def claude(message, speed):
            return {'timestamp': '2026-12-01T12:00:00Z', 'type': 'assistant', 'sessionId': 's', 'requestId': message, 'message': {
                'id': message, 'model': 'claude-opus-5-6', 'usage': {'input_tokens': 1000, 'output_tokens': 100, 'speed': speed}}}

        write(sessions / 'kept.jsonl', *codex_lines('kept'))
        write(sessions / 'deleted.jsonl', *codex_lines('deleted'))
        write(projects / 's.jsonl', claude('m1', 'standard'), claude('m2', 'fast'))  # $0.006 + $0.012

        def totals():
            period = usage(home, data)
            cost = sum(p['estimatedCost'] for p in period['projects'])
            assert close(cost, period['estimatedCost']), (cost, period['estimatedCost'])
            assert close(sum(d['estimatedCost'] for p in period['projects'] for d in p['days']), cost), period['projects']
            return period['agents'][0], period['agents'][1]

        anthropic, codex = totals()
        assert close(anthropic['estimatedCost'], 0.018), anthropic
        assert close(codex['estimatedCost'], 0.0588 * 2), codex
        assert (codex['inputTokens'], codex['cacheReadTokens'], codex['cacheWriteTokens'], codex['outputTokens'], codex['requests']) == \
            (6000, 2000, 1000, 600, 6), codex

        # As an older version left it: no fast mode, no parser format. One log is since deleted.
        cache, = data.glob('usage-cache*.json')
        old = json.loads(cache.read_text())
        for state in old['files'].values():
            for key in ('format', 'fast', 'fastBuckets', 'fast_buckets'):
                state.pop(key, None)
            for key in ('fast', 'prev_write'):
                state.get('codex', {}).pop(key, None)
            if len(state.get('previous') or []) == 6:
                state['previous'].pop()
        cache.write_text(json.dumps(old))
        (sessions / 'deleted.jsonl').unlink()
        # A counted log replaced by a longer line still being written keeps its counts until there is one to read.
        (sessions / 'kept.jsonl').rename(sessions / 'aside')
        (sessions / 'kept.jsonl').write_text('{"padding":"' + 'x' * 5000)
        assert totals()[1]['requests'] == 6, 'an unfinished log keeps its history'
        for shorter in ('', '{"pad'):
            (sessions / 'kept.jsonl').write_text(shorter)
            assert totals()[1]['requests'] == 6, 'so does one that is now empty or shorter'
        (sessions / 'aside').replace(sessions / 'kept.jsonl')
        for _ in range(2):
            anthropic, codex = totals()
            assert close(anthropic['estimatedCost'], 0.018) and anthropic['requests'] == 2, anthropic
            assert codex['requests'] == 6 and codex['totalTokens'] == 9600, ('a deleted log keeps its history', codex)
            assert close(codex['estimatedCost'], 0.0588 + 0.0414), ('the kept log is read again, once', codex)
        # A report without the cache-write total leaves it where it was.
        def partial(total, written):
            line = tokens(total, 0, 0, 0)
            if written is not None:
                line['payload']['info']['total_token_usage']['cache_write_input_tokens'] = written
            else:
                del line['payload']['info']['total_token_usage']['cache_write_input_tokens']
            return line
        write(sessions / 'partial.jsonl', *codex_lines('partial')[:2], partial(1000, 1000), partial(1100, None), partial(1200, 1000))
        assert totals()[1]['totalTokens'] == 9600 + 1200
        # Writes reported after their input are counted as later input arrives, never on top of it.
        late = [partial(1000, 200), partial(2000, None), partial(2100, 1200)]
        write(sessions / 'late.jsonl', *codex_lines('late')[:2], *late)
        codex = totals()[1]
        assert codex['totalTokens'] == 10800 + 2100, codex
        written = codex['cacheWriteTokens']
        with (sessions / 'late.jsonl').open('a') as handle:
            handle.write(json.dumps(partial(4000, 1200)) + '\n')
        codex = totals()[1]
        assert codex['totalTokens'] == 10800 + 4000 and codex['cacheWriteTokens'] == written + 900, codex

        # A request copied into an earlier log moves there when the later log no longer has it.
        write(projects / 'z.jsonl', claude('shared', 'standard'))
        before = totals()[0]['requests']
        write(projects / 'a.jsonl', claude('shared', 'standard'))
        assert totals()[0]['requests'] == before
        old = json.loads(cache.read_text())
        for state in old['files'].values():
            state.pop('format')
        cache.write_text(json.dumps(old))
        write(projects / 'z.jsonl', claude('replacement', 'standard'), claude('replacement', 'standard'))
        for _ in range(2):
            assert totals()[0]['requests'] == before + 1, 'the upgrade lost a request two logs share'
    print('PASS fast mode, cache writes, and upgrading an older cache', flush=True)


check_fast_mode()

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

    # Your Claude account, through a local stand-in for Anthropic's usage endpoint.
    served = {'count': 0, 'status': 200, 'auth': None, 'beta': None}
    account_reply = json.loads((FIXTURE / 'claude-account-usage.json').read_text())
    for obj in [account_reply, account_reply['limits'][0], account_reply['limits'][2]['scope']['model'], account_reply['spend']['used']]:
        obj['account_metadata'] = 'private-test-marker'
    body = json.dumps(account_reply).encode()
    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == '/elsewhere':
                # Where the 302 below points. Answers with good limits, so a client that followed the
                # redirect would succeed, and be caught.
                served['followed'] = served.get('followed', 0) + 1
                self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers()
                self.wfile.write(body)
                return
            served['count'] += 1
            if served.get('during'):
                served.pop('during')()
            served['auth'] = self.headers.get('Authorization'); served['beta'] = self.headers.get('anthropic-beta')
            self.send_response(served['status']); self.send_header('Content-Type', 'application/json')
            if served['status'] == 302:
                self.send_header('Location', '/elsewhere')
            self.end_headers()
            self.wfile.write(served.get('body', body) if served['status'] == 200 else b'{"error":"nope"}')
            if served.get('replace'):
                served.pop('replace')(); served['status'] = 200
        def log_message(self, *args): pass
    server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    credentials = temporary / 'credentials.json'
    def write_credentials(expires_ms):
        credentials.write_text(json.dumps({'claudeAiOauth': {'accessToken': 'test-token-123', 'refreshToken': 'refresh-xyz', 'expiresAt': expires_ms}}))
    account_env = {'BARISTA_CLAUDE_CREDENTIALS': str(credentials), 'BARISTA_CLAUDE_USAGE_URL': f'http://127.0.0.1:{server.server_port}/api/oauth/usage'}
    write_credentials(int((time.time() + 3600) * 1000))
    # A user's ~/.curlrc must never apply (it could trace headers or add URLs).
    (home / '.curlrc').write_text(f'trace-ascii = "{temporary / "curl-trace.txt"}"\n')
    result = json.loads(run(home, data, 'limits', 'refresh', '--json', extra=account_env).stdout)
    assert result['ok'] is True and result['message'] == 'Claude account limits updated.', result
    assert not (temporary / 'curl-trace.txt').exists(), '~/.curlrc was used'
    (home / '.curlrc').unlink()
    assert served['count'] == 1 and served['auth'] == 'Bearer test-token-123' and served['beta'] == 'oauth-2025-04-20', served
    saved = (data / 'claude-account-limits.json').read_text()
    assert 'test-token-123' not in saved and 'refresh-xyz' not in saved, 'the token is never written'
    assert 'private-test-marker' not in saved, 'only displayed limit and spend fields are saved'
    invalid = json.loads(credentials.read_text())
    invalid['claudeAiOauth']['accessToken'] = 'invalid\nvalue'
    credentials.write_text(json.dumps(invalid))
    assert json.loads(run(home, data, 'limits', 'refresh', '--json', extra=account_env, ok=False).stdout)['ok'] is False
    assert served['count'] == 1, 'malformed credentials must be rejected before the request'
    claude = report(home, data)['limits'][0]
    windows = {w['id']: w for w in claude['windows']}
    assert claude['source'] == 'Claude account' and claude['available'], claude
    # Window ids stay the same as 0.0.8's status-line ids, so scripts keep working.
    assert windows['five_hour']['label'] == 'Session' and windows['five_hour']['usedPercent'] == 24 and windows['five_hour']['windowMinutes'] == 300, windows
    assert windows['seven_day']['label'] == 'Weekly' and windows['seven_day']['usedPercent'] == 8 and windows['seven_day']['resetsAt'].startswith('2100-01-08'), windows
    assert windows['seven_day_fable']['label'] == 'Weekly · Fable' and windows['seven_day_fable']['usedPercent'] == 0, windows
    text = run(home, data, 'usage', '--period', 'today').stdout
    assert 'Extra usage 5% ($12.50 of $250.00)' in text, text
    assert windows['extra_usage']['usedUSD'] == 12.5 and windows['extra_usage']['limitUSD'] == 250 and windows['extra_usage']['usedPercent'] == 5, windows
    # An expired login is never used (or refreshed); a failed request keeps the last good result.
    write_credentials(int((time.time() - 60) * 1000))
    expired = json.loads(run(home, data, 'limits', 'refresh', '--json', extra=account_env, ok=False).stdout)
    assert expired['ok'] is False and 'expired' in expired['message'], expired
    assert served['count'] == 1, 'an expired token must not be sent'
    write_credentials(int((time.time() + 3600) * 1000)); served['status'] = 500
    run(home, data, 'limits', 'refresh', extra=account_env, ok=False)
    assert served['count'] == 2 and report(home, data)['limits'][0]['source'] == 'Claude account', 'errors keep the previous result'
    # A newer status line reply without limits doesn't hide the account's.
    for nothing in ({}, {'five_hour': None}, {'limits': []}):
        run(home, data, 'statusline', stdin=json.dumps({'model': {'display_name': 'Opus'}, 'rate_limits': nothing}))
    assert report(home, data)['limits'][0]['source'] == 'Claude account', 'an empty reply keeps the usable limits'
    # Nor does the account's own reply, while the last limits are still open.
    before = (data / 'claude-account-limits.json').read_text()
    for nothing in ({'limits': []}, {'limits': [{'kind': 'session', 'percent': True}]}, {'limits': [], 'spend': {'enabled': True, 'percent': 10}}):
        served.update(status=200, body=json.dumps(nothing).encode())
        run(home, data, 'limits', 'refresh', extra=account_env)
        assert (data / 'claude-account-limits.json').read_text() == before, 'a reply without plan limits keeps them'
    served.pop('body'); served['count'] = 2
    # A login replaced since it was read (by signing in again) is read once more, not reported as refused.
    if 'rust' not in Path(cli).parts:  # Only the Mac app remembers a login between requests.
        served['status'] = 401
        served['replace'] = lambda: credentials.write_text(credentials.read_text().replace('test-token-123', 'test-token-456'))
        run(home, data, 'limits', 'refresh', extra=account_env)
        assert served['count'] == 4 and served['auth'] == 'Bearer test-token-456', served
        served['status'] = 401
        run(home, data, 'limits', 'refresh', extra=account_env, ok=False)
        assert served['count'] == 5, 'the same refused login is not sent twice'
        # Signing in while another process asks with the old login: its reply is dropped, and so is anything older.
        write_credentials(int((time.time() + 3600) * 1000)); served['status'] = 200
        marker = data / 'claude-sign-in'
        before = (data / 'claude-account-limits.json').read_text()
        served['during'] = lambda: marker.write_text('0 another-sign-in')
        dropped = run(home, data, 'limits', 'refresh', extra=account_env, ok=False)
        assert 'login changed' in dropped.stdout + dropped.stderr, dropped
        assert (data / 'claude-account-limits.json').read_text() == before
        # A Claude app reading from just before signing in may be another account's, even in the same second.
        switched = temporary / 'switched-data'
        (switched / 'claude-app').mkdir(parents=True)
        at = int(time.time()) - 5
        (switched / 'claude-app' / 'plan-usage-history.json').write_text(json.dumps({'samples': [{'t': at * 1000 + 400, 'u': {'fh': 82}}]}))
        for moment, shown in ((at + 0.3, True), (at + 0.462, False)):
            (switched / 'claude-sign-in').write_text(f'{moment} invented')
            assert report(home, switched)['limits'][0]['available'] is shown, (moment, shown)
        # A saved result that couldn't be deleted is still hidden, and one from the sign-in's own second is shown.
        observed = datetime.datetime.fromisoformat(json.loads(before)['observedAt'].replace('Z', '+00:00')).timestamp()
        for moment, shown in ((observed + 1.2, False), (observed + 0.9, True)):
            marker.write_text(f'{moment} invented')
            assert report(home, data)['limits'][0]['available'] is shown, (moment, shown)
        marker.unlink()
        # A read-only lock still works; one that another process never lets go of fails instead of hanging.
        served['during'] = None
        lock = data / 'claude-sign-in.lock'
        lock.chmod(0o400)
        run(home, data, 'limits', 'refresh', extra=account_env)
        import fcntl
        with lock.open() as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            stuck = run(home, data, 'limits', 'refresh', extra=account_env, ok=False)
            assert 'save the result' in stuck.stdout + stuck.stderr, stuck
        served['count'] = 2
    served['status'] = 302
    run(home, data, 'limits', 'refresh', extra=account_env, ok=False)
    assert served['count'] == 3 and 'followed' not in served, f'a redirect is never followed: {served}'
    assert report(home, data)['limits'][0]['source'] == 'Claude account', 'redirects are refused and keep the previous result'
    # The endpoint override only applies together with a test credentials file.
    no_creds = {'BARISTA_CLAUDE_USAGE_URL': account_env['BARISTA_CLAUDE_USAGE_URL'], 'BARISTA_CLAUDE_CREDENTIALS': ''}
    before = served['count']
    if sys.platform != 'darwin':  # On macOS this would read the real Keychain.
        override_home = temporary / 'override-home'
        (override_home / '.claude').mkdir(parents=True)
        (override_home / '.claude' / '.credentials.json').write_text(credentials.read_text())
        run(override_home, data, 'limits', 'refresh', extra=no_creds, ok=False)
        assert served['count'] == before, 'without a test credentials file the override is ignored'
    saved_path = data / 'claude-account-limits.json'
    # Older builds saved the full response. Both readers still recognize its fallback windows.
    legacy = {'five_hour': {'utilization': 33, 'account_metadata': 'private-test-marker'},
              'seven_day': {'utilization': 14}, 'spend': {'enabled': False, 'note': 'private-test-marker'}}
    saved_path.write_text(json.dumps({'observedAt': json.loads(saved)['observedAt'], 'usage': legacy}))
    def legacy_windows():
        return [(w['id'], w['usedPercent']) for w in report(home, data)['limits'][0]['windows']]
    assert legacy_windows() == [('five_hour', 33), ('seven_day', 14)]
    body = json.dumps(legacy).encode()
    served['status'] = 200
    run(home, data, 'limits', 'refresh', extra=account_env)
    assert json.loads(saved_path.read_text())['usage'] == {'five_hour': {'utilization': 33}, 'seven_day': {'utilization': 14}}
    assert legacy_windows() == [('five_hour', 33), ('seven_day', 14)]
    # Account results older than an hour are not shown.
    saved_json = json.loads(saved_path.read_text())
    saved_json['observedAt'] = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=2)).strftime('%Y-%m-%dT%H:%M:%SZ')
    saved_path.write_text(json.dumps(saved_json))
    assert report(home, data)['limits'][0]['source'] != 'Claude account', 'stale account results are ignored'
    assert json.loads(credentials.read_text())['claudeAiOauth']['refreshToken'] == 'refresh-xyz', 'the login is never modified'
    server.shutdown()
    print('PASS limits: Codex windows, plan and credits; Claude status line, reset windows, Claude app fallback (stale ignored); Claude account fetch, never sends an expired token, keeps results on errors', flush=True)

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

    # Your ChatGPT account, through a local stand-in for ChatGPT's usage endpoint.
    import base64
    def jwt(exp):
        part = lambda value: base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip('=')
        return f"{part({'alg': 'none'})}.{part({'exp': exp, 'sub': 'user-123'})}.signature"
    chatgpt = {'count': 0, 'status': 200, 'auth': None, 'account': None, 'agent': None,
               'body': (FIXTURE / 'codex-account-usage.json').read_bytes()}
    class ChatGPT(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == '/elsewhere':
                # Where the 302 below points: good limits, so following the redirect would succeed.
                chatgpt['followed'] = chatgpt.get('followed', 0) + 1
                self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers()
                self.wfile.write(json.dumps({'plan_type': 'followed', 'rate_limit': {'primary_window': {'used_percent': 1, 'limit_window_seconds': 18000, 'reset_at': 4102444800}}}).encode())
                return
            chatgpt['count'] += 1
            chatgpt['auth'] = self.headers.get('Authorization'); chatgpt['account'] = self.headers.get('ChatGPT-Account-Id')
            chatgpt['agent'] = self.headers.get('User-Agent')
            self.send_response(chatgpt['status']); self.send_header('Content-Type', 'application/json')
            if chatgpt['status'] == 302:
                self.send_header('Location', '/elsewhere')
            self.end_headers()
            self.wfile.write(chatgpt['body'] if chatgpt['status'] == 200 else b'{"error":"nope"}')
        def log_message(self, *args): pass
    chatgpt_server = http.server.HTTPServer(('127.0.0.1', 0), ChatGPT)
    threading.Thread(target=chatgpt_server.serve_forever, daemon=True).start()
    codex_auth = temporary / 'codex-auth.json'
    def write_codex_auth(token, account='acct-1'):
        tokens = {'id_token': 'id-secret', 'access_token': token, 'refresh_token': 'refresh-abc'}
        if account:
            tokens['account_id'] = account
        codex_auth.write_text(json.dumps({'auth_mode': 'chatgpt', 'OPENAI_API_KEY': None, 'tokens': tokens}))
    codex_env = {'BARISTA_CODEX_AUTH': str(codex_auth), 'BARISTA_CODEX_USAGE_URL': f'http://127.0.0.1:{chatgpt_server.server_port}/backend-api/wham/usage'}
    def refresh_codex(ok=True):
        return json.loads(run(home, data, 'limits', 'refresh', '--agent', 'codex', '--json', extra=codex_env, ok=ok).stdout)
    token = jwt(int(time.time()) + 3600)
    write_codex_auth(token)
    result = refresh_codex()
    assert result == {'ok': True, 'message': 'ChatGPT account limits updated.'}, result
    assert chatgpt['count'] == 1 and chatgpt['auth'] == f'Bearer {token}' and chatgpt['account'] == 'acct-1', chatgpt
    assert chatgpt['agent'].startswith('Barista/'), chatgpt['agent']
    saved_path = data / 'codex-account-limits.json'
    saved = saved_path.read_text()
    for secret in (token, 'refresh-abc', 'id-secret', 'someone@example.com', 'user-123', 'acct-1'):
        assert secret not in saved, f'{secret} must never be written'
    assert sorted(json.loads(saved)['usage']) == ['credits', 'plan_type', 'rate_limit'], saved
    codex = report(home, data)['limits'][1]
    windows = {w['id']: w for w in codex['windows']}
    assert codex['source'] == 'ChatGPT account' and codex['available'] and codex['plan'] == 'plus', codex
    assert codex['credits'] == {'balance': '1200.0000000000', 'unlimited': False}, codex
    assert windows['primary']['label'] == '5-hour' and windows['primary']['usedPercent'] == 20 and windows['primary']['windowMinutes'] == 300, windows
    assert windows['primary']['resetsAt'] == '2100-01-01T00:00:00Z' and not windows['primary']['reset'], windows
    assert windows['secondary']['label'] == 'Weekly' and windows['secondary']['usedPercent'] == 41.5 and windows['secondary']['windowMinutes'] == 10080, windows
    assert windows['secondary']['resetsAt'].startswith('2100-01-02'), windows
    text = run(home, data, 'usage').stdout
    assert '5-hour 20%' in text and 'Weekly 42%' in text, text
    # A plan with one window and no credits, as ChatGPT reports it.
    chatgpt['body'] = json.dumps({'plan_type': 'prolite', 'email': 'someone@example.com', 'rate_limit': {
        'primary_window': {'used_percent': 7, 'limit_window_seconds': 604800, 'reset_at': 4102444800}, 'secondary_window': None}}).encode()
    write_codex_auth('opaque-token', account=None)
    assert refresh_codex()['ok'] and chatgpt['auth'] == 'Bearer opaque-token' and chatgpt['account'] is None, 'a token with no readable expiry is sent as it is'
    codex = report(home, data)['limits'][1]
    assert [w['id'] for w in codex['windows']] == ['primary'] and codex['windows'][0]['label'] == 'Weekly' and codex['credits'] is None, codex
    assert codex['plan'] == 'prolite' and codex['source'] == 'ChatGPT account', codex
    # An expired login is never sent (or refreshed); failures keep the last good result.
    before = chatgpt['count']
    write_codex_auth(jwt(int(time.time()) - 60))
    expired = refresh_codex(ok=False)
    assert expired['ok'] is False and 'expired' in expired['message'] and chatgpt['count'] == before, (expired, chatgpt)
    write_codex_auth(token); chatgpt['status'] = 500
    assert refresh_codex(ok=False)['message'] == 'ChatGPT replied 500.'
    assert chatgpt['count'] == before + 1 and report(home, data)['limits'][1]['source'] == 'ChatGPT account', 'errors keep the previous result'
    chatgpt['status'] = 302
    assert not refresh_codex(ok=False)['ok']
    assert chatgpt['count'] == before + 2 and 'followed' not in chatgpt, f'a redirect is never followed: {chatgpt}'
    assert report(home, data)['limits'][1]['plan'] == 'prolite', 'redirects are refused and keep the previous result'
    # No ChatGPT sign-in (an API key only), and the override without a test login file.
    codex_auth.write_text(json.dumps({'auth_mode': 'apikey', 'OPENAI_API_KEY': 'sk-test', 'tokens': None}))
    missing = refresh_codex(ok=False)
    assert missing['message'] == 'No Codex login found.', missing
    before = chatgpt['count']
    run(home, data, 'limits', 'refresh', '--agent', 'codex', extra={'BARISTA_CODEX_USAGE_URL': codex_env['BARISTA_CODEX_USAGE_URL'], 'BARISTA_CODEX_AUTH': ''}, ok=False)
    assert chatgpt['count'] == before, 'without a test login file the override is ignored (the fixture home has no Codex login)'
    # Plain `limits refresh` still means Claude.
    write_credentials(int((time.time() - 60) * 1000))
    for agent in ([], ['--agent', 'claude']):
        assert 'Claude Code' in json.loads(run(home, data, 'limits', 'refresh', *agent, '--json', extra=account_env, ok=False).stdout)['message']
    run(home, data, 'limits', 'refresh', '--agent', 'cursor', ok=False)
    # Account results older than an hour are not shown: Codex's logs take over again.
    saved_json = json.loads(saved_path.read_text())
    saved_json['observedAt'] = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=2)).strftime('%Y-%m-%dT%H:%M:%SZ')
    saved_path.write_text(json.dumps(saved_json))
    assert report(home, data)['limits'][1]['source'] == 'Codex', 'stale account results are ignored'
    chatgpt_server.shutdown()
    print('PASS ChatGPT account: live limits, plan and credits; only limits are saved; never sends an expired token; keeps results on errors', flush=True)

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

    # A log entry with an empty model ID counts as "unknown" instead of ending Barista, also once cached.
    blank_home, blank_data = temporary / 'blank-home', temporary / 'blank-data'
    (blank_home / '.claude' / 'projects' / 'p').mkdir(parents=True)
    log = blank_home / '.claude' / 'projects' / 'p' / 's.jsonl'
    log.write_text(entry(now - datetime.timedelta(minutes=1), 'm3').replace('claude-opus-5-5', ''))
    blank = usage(blank_home, blank_data)
    assert blank['totalTokens'] == 100 and [m['model'] for m in blank['agents'][0]['models']] == ['unknown'], blank
    cache = next(blank_data.glob('usage-cache*.json'))
    assert 'unknown\\u001f' in cache.read_text(), 'the cache key this test rewrites'
    cache.write_text(cache.read_text().replace('unknown\\u001f', '\\u001f'))
    blank = usage(blank_home, blank_data)
    assert blank['totalTokens'] == 100 and [m['model'] for m in blank['agents'][0]['models']] == ['unknown'], blank
    print('PASS empty model IDs: counted as unknown, from logs and from an older cache', flush=True)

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
    refused = run(empty, fresh, 'hooks', 'install', '--agent', 'cursor', '--settings', str(settings), ok=False)
    assert 'Grok Build' in refused.stderr and '--agent cursor' not in settings.read_text(), refused
    # Hooks an earlier version connected can still be checked and removed.
    def connected(**hooks):
        ours = {'command': f"'{cli}' hook --agent cursor", 'timeout': 10}
        events = ['beforeSubmitPrompt', 'postToolUse', 'afterAgentResponse', 'stop', 'sessionEnd']
        settings.write_text(json.dumps({'version': 1, 'hooks': {e: hooks.get(e, []) + [ours] for e in events}}))
    connected(stop=[{'command': './hooks/audit.sh'}])
    assert not hooks_cmd('status').startswith('Not connected')
    hooks_cmd('uninstall')
    assert json.loads(settings.read_text()) == {'version': 1, 'hooks': {'stop': [{'command': './hooks/audit.sh'}]}}
    connected(); hooks_cmd('uninstall')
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
        print('PASS retired Cursor hooks: new connections refused, old ones removed cleanly (setup check skipped on Windows)', flush=True)
        print('All usage checks passed.', flush=True)
        raise SystemExit(0)
    # Grok Build is the grok CLI (~/.grok) and the app that was Cursor (~/.cursor). Either one is enough.
    app_only = temporary / 'grok-app-home'
    (app_only / '.cursor').mkdir(parents=True)
    def grok(*args):
        return run(app_only, fresh, 'hooks', *args, '--agent', 'grok', extra={'GROK_HOME': ''}).stdout
    assert grok('status').startswith('Not connected')
    grok('install')
    app_hooks = json.loads((app_only / '.cursor' / 'hooks.json').read_text())
    assert set(app_hooks['hooks']) == {'beforeSubmitPrompt', 'postToolUse', 'afterAgentResponse', 'stop', 'sessionEnd'}, app_hooks
    assert not (app_only / '.grok').exists() and grok('status').startswith('Connected'), grok('status')
    (app_only / '.grok').mkdir()
    assert grok('status').startswith('Needs repair'), 'the CLI arrived later and is not connected yet'
    grok('install')
    assert grok('status').startswith('Connected') and (app_only / '.grok' / 'hooks' / 'barista.json').exists()
    # An unreadable desktop file doesn't stop the CLI's hooks from being removed.
    broken = app_only / '.cursor' / 'hooks.json'
    good = broken.read_text()
    broken.write_text('{')
    run(app_only, fresh, 'hooks', 'uninstall', '--agent', 'grok', extra={'GROK_HOME': ''}, ok=False)
    assert not (app_only / '.grok' / 'hooks' / 'barista.json').exists() and broken.read_text() == '{'
    broken.write_text(good)
    grok('install')
    if os.name != 'nt':
        # Installed but never run: the command is enough, and both programs are connected at once.
        early = temporary / 'grok-early-home'
        (early / '.local' / 'bin').mkdir(parents=True)
        for name in ('grok', 'cursor-agent'):
            (early / '.local' / 'bin' / name).write_text('#!/bin/sh\n')
            (early / '.local' / 'bin' / name).chmod(0o755)
        run(early, fresh, 'hooks', 'install', '--agent', 'grok', extra={'GROK_HOME': ''})
        assert (early / '.grok' / 'hooks' / 'barista.json').exists() and (early / '.cursor' / 'hooks.json').exists()
    # The grok CLI may run both sets of hooks for one session: only its own counts.
    def grok_app_prompt(conversation, **environment):
        reply = run(app_only, app_only / 'data', 'hook', '--agent', 'cursor', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch',
                    stdin=json.dumps({'hook_event_name': 'beforeSubmitPrompt', 'conversation_id': conversation, 'generation_id': 'g', 'prompt': 'Invented'}),
                    extra={'GROK_HOME': '', 'GROK_SESSION_ID': '', 'GROK_HOOK_EVENT': '', **environment})
        assert json.loads(reply.stdout) == {'continue': True}, reply.stdout
    log = app_only / 'data' / 'cursor-usage.jsonl'
    grok_app_prompt('same', GROK_SESSION_ID='same')
    assert not log.exists(), 'the CLI session is not counted twice'
    native = app_only / '.grok' / 'hooks' / 'barista.json'
    complete = native.read_text()
    partial = json.loads(complete)
    del partial['hooks']['UserPromptSubmit']
    native.write_text(json.dumps(partial))
    grok_app_prompt('partial', GROK_SESSION_ID='partial')
    assert len(log.read_text().splitlines()) == 1, 'incomplete CLI hooks never swallow a prompt'
    log.unlink()
    native.write_text(complete)
    grok_app_prompt('app')
    assert len(log.read_text().splitlines()) == 1 and not (app_only / 'data' / 'prompts.jsonl').exists(), 'prompts stay unsaved by default'
    (app_only / 'data' / 'prompt-settings.json').write_text('{"grok": true}')
    grok_app_prompt('app')
    [saved_prompt] = [json.loads(l) for l in (app_only / 'data' / 'prompts.jsonl').read_text().splitlines()]
    assert saved_prompt['agent'] == 'grok' and saved_prompt['text'] == 'Invented', saved_prompt
    grok('uninstall')
    assert not (app_only / '.cursor' / 'hooks.json').exists() and not (app_only / '.grok' / 'hooks' / 'barista.json').exists()
    assert grok('status').startswith('Not connected')
    print('PASS Grok Build: connects the CLI, the desktop app or both, counts a session once, disconnects both', flush=True)
    (empty / '.cursor').mkdir()
    (empty / '.grok').mkdir(exist_ok=True)
    setup = run(empty, fresh, 'setup', '--socket', str(temporary / 'none' / 'control.sock'), '--no-launch', ok=False)
    assert 'Connected Grok Build' in setup.stdout and 'Connected Cursor' not in setup.stdout, setup
    assert (empty / '.grok' / 'hooks' / 'barista.json').exists()
    assert (empty / '.cursor' / 'hooks.json').exists(), 'the Grok Build desktop app reads this file'
    print('PASS former Cursor hooks: refused by that name, removed cleanly, and set up as Grok Build', flush=True)
    print('All usage checks passed.', flush=True)
