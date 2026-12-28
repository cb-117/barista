import Foundation

/// The page `barista report` writes: one self-contained HTML file (nothing loaded from the network).
///
/// This is the one template for every platform: the Rust build (rust/barista/build.rs) extracts the
/// text between the `#"""` markers below. The report JSON replaces the data placeholder; see the
/// "Visual report" section of docs/USAGE.md. Text from the data is only ever set with textContent.
public enum ReportTemplate {
    public static let html = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:">
<title>Barista · Usage report</title>
<style>
  :root {
    color-scheme: light;
    --bg: #F9F9F9; --card: #FFFFFF; --line: #E4E4E4; --track: #EDEDED;
    --text: #1F1F1F; --muted: #6B6B6B; --faint: #8F8F8F;
    --accent: #A84A1F; --accent-text: #9E4620; --accent-soft: rgba(199, 90, 43, 0.10);
    --s1: #2a78d6; --s2: #eb6834; --s3: #1baf7a; --s4: #eda100; --s5: #e87ba4; --s6: #008300; --other: #A3A3A3;
    --radius: 12px;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      color-scheme: dark;
      --bg: #202020; --card: #2C2C2C; --line: #3D3D3D; --track: #383838;
      --text: #F1F1F1; --muted: #A3A3A3; --faint: #8A8A8A;
      --accent: #C75A2B; --accent-text: #F0956A; --accent-soft: rgba(199, 90, 43, 0.20);
      --s1: #3987e5; --s2: #d95926; --s3: #199e70; --s4: #c98500; --s5: #d55181; --s6: #008300; --other: #6B6B6B;
    }
  }
  * { box-sizing: border-box; }
  /* The hidden attribute always hides, whatever display a rule below sets. */
  [hidden] { display: none !important; }
  body { margin: 0; background: var(--bg); color: var(--text); font: 14px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif; }
  main { max-width: 1080px; margin: 0 auto; padding: 28px 24px 48px; }
  header { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; margin-bottom: 20px; }
  header .cup { width: 30px; height: 30px; color: var(--accent-text); flex: none; }
  h1 { font-size: 22px; margin: 0; font-weight: 650; }
  header .sub { color: var(--muted); font-size: 12.5px; }
  header .grow { flex: 1; }
  .seg { display: inline-flex; background: var(--track); border-radius: 9px; padding: 3px; gap: 2px; }
  .seg button { border: 0; background: transparent; color: var(--muted); font: inherit; font-size: 13px; padding: 5px 12px; border-radius: 7px; cursor: pointer; }
  .seg button[aria-pressed="true"] { background: var(--card); color: var(--text); font-weight: 600; box-shadow: 0 1px 2px rgba(0,0,0,.12); }
  .seg button:focus-visible, .rowtoggle:focus-visible { outline: 2px solid var(--accent-text); outline-offset: 2px; }
  .tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 12px; margin-bottom: 16px; }
  .tile { background: var(--card); border: 1px solid var(--line); border-radius: var(--radius); padding: 14px 16px; }
  .tile .label { color: var(--muted); font-size: 12px; }
  .tile .value { font-size: 26px; font-weight: 650; font-variant-numeric: tabular-nums; margin-top: 2px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .tile { min-width: 0; }
  .tile .note { color: var(--faint); font-size: 11.5px; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: var(--radius); padding: 16px 18px; margin-bottom: 16px; }
  .card h2 { font-size: 15px; margin: 0; font-weight: 650; }
  .card .head { display: flex; align-items: center; gap: 12px; margin-bottom: 12px; flex-wrap: wrap; }
  .card .head .grow { flex: 1; }
  .card .hint { color: var(--muted); font-size: 12px; }
  .bars { display: grid; grid-template-columns: minmax(90px, 200px) 1fr; gap: 6px 12px; align-items: center; }
  .bars .name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 13px; }
  .bars .track { position: relative; height: 22px; display: flex; align-items: center; gap: 8px; }
  .bars .fill { height: 14px; border-radius: 0 4px 4px 0; background: var(--accent); min-width: 2px; }
  .bars .val { color: var(--muted); font-size: 12px; font-variant-numeric: tabular-nums; white-space: nowrap; }
  .legend { display: flex; flex-wrap: wrap; gap: 6px 14px; font-size: 12px; color: var(--muted); margin-bottom: 8px; }
  .legend span { display: inline-flex; align-items: center; gap: 6px; }
  .legend i { width: 10px; height: 10px; border-radius: 3px; display: inline-block; }
  svg { display: block; width: 100%; height: auto; overflow: visible; }
  svg text { fill: var(--muted); font-size: 11px; font-family: inherit; }
  svg .grid { stroke: var(--line); stroke-width: 1; }
  svg .hit { fill: transparent; }
  .tip { position: fixed; pointer-events: none; z-index: 10; background: var(--card); color: var(--text); border: 1px solid var(--line); border-radius: 8px; padding: 8px 10px; font-size: 12px; box-shadow: 0 4px 16px rgba(0,0,0,.18); max-width: 280px; display: none; }
  .tip b { display: block; margin-bottom: 2px; }
  .tip .m { color: var(--muted); }
  table { width: 100%; border-collapse: collapse; font-size: 13px; }
  th { text-align: left; font-weight: 600; color: var(--muted); font-size: 12px; padding: 6px 8px; border-bottom: 1px solid var(--line); white-space: nowrap; }
  td { padding: 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
  td.n, th.n { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
  td .path { color: var(--faint); font-size: 11.5px; word-break: break-all; }
  tr.detail td { background: var(--accent-soft); font-size: 12.5px; }
  tr.detail td.indent { padding-left: 28px; }
  .rowtoggle { border: 0; background: none; color: inherit; font: inherit; cursor: pointer; padding: 0; text-align: left; display: inline-flex; gap: 6px; align-items: baseline; }
  .rowtoggle .chev { color: var(--muted); display: inline-block; width: 10px; transition: transform .15s; }
  .rowtoggle[aria-expanded="true"] .chev { transform: rotate(90deg); }
  .swatch { width: 9px; height: 9px; border-radius: 3px; display: inline-block; margin-right: 6px; flex: none; }
  .agents { color: var(--muted); font-size: 12px; }
  .empty { color: var(--muted); padding: 24px 0; text-align: center; }
  footer { color: var(--muted); font-size: 12px; line-height: 1.5; }
  footer p { margin: 4px 0; }
  .filter { display: flex; align-items: center; gap: 10px; margin: -6px 0 14px; color: var(--muted); font-size: 12.5px; }
  .filter b { color: var(--text); font-weight: 600; }
  .linkbtn { border: 0; background: none; color: var(--accent-text); font: inherit; padding: 0; cursor: pointer; }
  .linkbtn:hover { text-decoration: underline; }
  .linkbtn:focus-visible, .iconbtn:focus-visible, .btn:focus-visible { outline: 2px solid var(--accent-text); outline-offset: 2px; border-radius: 4px; }
  .iconbtn { border: 0; background: none; color: var(--muted); padding: 2px 4px; margin-left: 4px; border-radius: 5px; cursor: pointer; vertical-align: middle; display: none; }
  .iconbtn svg { width: 14px; height: 14px; display: inline-block; vertical-align: -2px; }
  .iconbtn:hover { color: var(--accent-text); background: var(--accent-soft); }
  html.embedded .iconbtn { display: inline-block; }
  .btn { border: 1px solid var(--line); background: var(--card); color: var(--text); font: inherit; font-size: 13px; padding: 5px 12px; border-radius: 8px; cursor: pointer; }
  .btn:hover { border-color: var(--faint); }
  .actions { position: relative; display: inline-flex; gap: 8px; }
  .menu { position: absolute; right: 0; top: calc(100% + 6px); z-index: 20; background: var(--card); border: 1px solid var(--line); border-radius: 10px; padding: 4px; min-width: 190px; box-shadow: 0 8px 24px rgba(0,0,0,.18); }
  .menu button { display: block; width: 100%; text-align: left; border: 0; background: none; color: var(--text); font: inherit; font-size: 13px; padding: 7px 10px; border-radius: 6px; cursor: pointer; }
  .menu button:hover, .menu button:focus-visible { background: var(--accent-soft); outline: none; }
  svg .day.dim { opacity: .3; }
  svg .hit { cursor: pointer; }
  .toast { position: fixed; left: 50%; bottom: 18px; transform: translateX(-50%); background: var(--text); color: var(--bg); font-size: 12.5px; padding: 6px 12px; border-radius: 8px; opacity: 0; transition: opacity .15s; pointer-events: none; z-index: 30; }
  .toast.show { opacity: .92; }
  .loading { color: var(--muted); padding: 60px 0; text-align: center; }
  /* Views: in Barista's window the report is split into tabs. In a browser everything shows. */
  html[data-view="projects"] .only-history, html[data-view="history"] .only-projects { display: none; }
  html.embedded #views { display: inline-flex; }
  #views { display: none; }
  html.embedded main { display: flex; flex-direction: column; }
  html.embedded main > * { order: 5; }
  html.embedded #filter { order: 1; } html.embedded #tiles { order: 2; } html.embedded #daily-card { order: 3; } html.embedded footer { order: 9; }
  html.embedded header { order: 0; }
  /* Inside the Mac window: no page header (the window's toolbar has the controls), the window's own
     background, and native density. */
  html.mac header { display: none; }
  html.mac body { background: transparent; font-size: 13px; }
  html.mac main { max-width: none; padding: 16px 20px 28px; }
  html.mac { --card: rgba(0,0,0,0.035); --line: rgba(0,0,0,0.08); --radius: 8px; }
  @media (prefers-color-scheme: dark) { html.mac { --card: rgba(255,255,255,0.05); --line: rgba(255,255,255,0.09); } }
  html.mac .tile .value { font-size: clamp(16px, 1.9vw, 22px); }
  html.mac td { padding: 5px 8px; }
  html.mac .card { padding: 12px 14px; margin-bottom: 12px; }
  html.mac .tiles, html.windows .tiles { gap: 10px; margin-bottom: 12px; grid-template-columns: repeat(auto-fit, minmax(128px, 1fr)); }
  /* Inside the Windows window: the header is the toolbar (tabs, period, export); no logo or title. */
  html.windows header .cup, html.windows header h1 { display: none; }
  html.windows main { max-width: none; padding: 16px 20px 28px; }
  /* While Barista saves an image or PDF: the whole report, on a solid background. */
  html.exporting .only-history:not([hidden]), html.exporting .only-projects:not([hidden]) { display: block !important; }
  html.exporting header, html.exporting .filter, html.exporting .iconbtn { display: none !important; }
  html.exporting body { background: var(--bg); }
  html.exporting.mac { --card: #FFFFFF; --line: #E4E4E4; }
  @media (prefers-color-scheme: dark) { html.exporting.mac { --card: #2C2C2C; --line: #3D3D3D; } }
  .share-choice { display:block; color:var(--muted); font-size:12px; margin:0 0 14px; text-align:right; }
  html.exporting .share-choice, html.exporting #overview { display:none; }
  th button { font:inherit; color:inherit; border:none; background:none; cursor:pointer; padding:0; }
  @media (prefers-reduced-motion: no-preference) {
    .card, .tile { animation: appear .22s ease-out; }
    @keyframes appear { from { opacity:.35; transform:translateY(4px); } }
  }
  @media print {
    .share-choice, #overview { display:none; }
    /* Paper is white: light colors whatever the screen uses. */
    html:root, html.mac, html.windows {
      color-scheme: light; --bg: #FFFFFF; --card: #FFFFFF; --line: #E4E4E4; --track: #EDEDED;
      --text: #1F1F1F; --muted: #6B6B6B; --faint: #8F8F8F; --accent-text: #9E4620; --other: #A3A3A3;
      --s1: #2a78d6; --s2: #eb6834; --s3: #1baf7a; --s4: #eda100; --s5: #e87ba4; --s6: #008300;
    }
    body { background: #fff; }
    .seg button:not([aria-pressed="true"]) { display: none; }
    .card, .tile { break-inside: avoid; }
  }
  #navigation, #controls, #overview { display:none; }
  html.desktop main { display:flex; flex-direction:column; max-width:1200px; }
  html.desktop main > * { order:5; min-width:0; }
  html.desktop header { order:0; margin-bottom:12px; }
  html.desktop header h1 { display:block; }
  html.desktop header .sub { font-size:11px; }
  html.desktop #views { display:none; }
  html.desktop #navigation { display:flex; order:1; gap:3px; flex-wrap:wrap; padding:4px;
    background:var(--card); border:1px solid var(--line); border-radius:12px; margin-bottom:14px; }
  #navigation .btn { padding:6px 10px; border-color:transparent; }
  #navigation .btn:hover, #commands .btn:hover { background:var(--track); }
  #navigation [aria-current], #navigation [aria-pressed=true] { color:var(--accent-text); background:var(--accent-soft); font-weight:650; }
  #navigation button:nth-last-child(2) { margin-left:auto; color:var(--muted); }
  html.desktop #controls { display:flex; order:2; gap:8px; flex-wrap:wrap; align-items:center; font-size:12px; color:var(--muted); margin-bottom:14px; }
  html.desktop .share-choice, html.desktop #filter { order:3; }
  html.desktop #tiles { order:4; }
  html.desktop footer { order:10; }
  html.desktop #overview { display:block; }
  html.desktop #overview:empty { display:none; }
  html.desktop[data-screen=dashboard] #overview { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,300px),1fr)); gap:12px; margin:0 0 16px; }
  html.desktop[data-screen=dashboard] #overview .card { margin:0; }
  @media (min-width:690px) and (max-width:971px) {
    html.desktop[data-screen=dashboard] #overview .card:last-child { grid-column:1/-1; }
  }
  html.desktop #daily-card { order:5; }
  html.desktop[data-screen=dashboard] #daily-card:not([hidden]),
  html.desktop[data-screen=usage] #daily-card:not([hidden]),
  html.desktop[data-screen=spend] #daily-card:not([hidden]) { display:block; }
  html.desktop[data-screen=history] #overview { order:6; }
  html.desktop[data-screen=history] .only-projects { display:block; order:7; }
  html.desktop #by-agent-card, html.desktop:not([data-screen=projects]):not([data-screen=history]) .only-projects { display:none; }
  html.desktop.monitoring main > :is(#tiles, #controls, #filter, .share-choice, #project-bars, footer),
  html.desktop.monitoring header :is(#actions,#periods) { display:none; }
  html.desktop .tiles { grid-template-columns:repeat(auto-fit,minmax(130px,1fr)); }
  html.desktop .tile .note { color:var(--muted); }
  html.desktop .tile .value { font-size:clamp(19px,2.4vw,26px); }
  html.desktop .card, html.desktop .tile { animation:none; }
  html.desktop .tile:first-child { background:var(--accent-soft); border-color:transparent; }
  html.desktop .tile:first-child .value { color:var(--accent-text); }
  html.desktop .stat { display:flex; align-items:center; gap:12px; justify-content:space-between; padding:10px 0; border-top:1px solid var(--line); overflow-wrap:anywhere; }
  .stat strong { font-weight:600; font-size:13px; }
  .stat .progress, .stat > .gauge { flex:0 0 32%; max-width:240px; text-align:right; }
  .prompt-tools { display:flex; flex-wrap:wrap; align-items:center; gap:8px; margin-bottom:8px; }
  .prompt-tools :is(input,select) { background:var(--card); color:var(--text); padding:6px 8px; border-radius:7px; border:1px solid var(--line); font:inherit; min-width:0; }
  .prompt-tools input { flex:1 1 200px; }
  .prompt { border-top:1px solid var(--line); padding:9px 0; }
  .prompt summary { cursor:pointer; }
  .prompt summary .first { display:block; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; font-size:13px; }
  .prompt[open] summary .first { display:none; }
  .prompt pre { font:inherit; font-size:13px; white-space:pre-wrap; overflow-wrap:anywhere; margin:8px 0; max-height:320px; overflow:auto; }
  .gauge { height:7px; border-radius:9px; overflow:hidden; background:var(--track); margin-top:5px; }
  .gauge div { height:100%; border-radius:9px; background:linear-gradient(95deg,var(--accent),#e48250); }
  #controls select, #controls input, #commands input { background:var(--card); color:var(--text); padding:6px 8px; max-width:172px; border-radius:7px; border:1px solid var(--line); font:inherit; }
  #commands { width:min(440px,92vw); padding:16px; border:1px solid var(--line); border-radius:16px; background:var(--card); color:var(--text); box-shadow:0 14px 50px #0003; }
  #commands::backdrop { background:rgba(16,12,8,.35); }
  #commands input { width:100%; max-width:none; }
  #commands > div { max-height:42vh; overflow:auto; margin:12px 0; }
  #commands .btn { width:100%; text-align:left; border:none; padding:10px; }
  html.desktop :is(.scroll,#table,#agents) { overflow:auto; }
  html.desktop .scroll { max-height:400px; }
  html.desktop th { position:sticky; top:0; background:var(--card); }
  html.desktop tr:hover { background:var(--accent-soft); }
  html.desktop .seg { flex-wrap:wrap; }
  #controls [aria-pressed=true] { color:var(--accent-text); background:var(--accent-soft); }
  html.desktop .filter { flex-wrap:wrap; }
  html.desktop .btn:focus-visible, html.desktop select:focus-visible { outline-offset:0; }
  @media (max-width:620px) {
    html.desktop main { padding:12px; }
    html.desktop .card { padding:12px; }
    html.desktop .tiles { grid-template-columns:repeat(2,minmax(0,1fr)); gap:8px; }
    html.desktop .tile .value { font-size:21px; }
    html.desktop .bars { grid-template-columns:minmax(72px,30%) minmax(0,1fr); }
    html.desktop .bars .fill { max-width:62%; }
    html.desktop #periods button { padding:5px 7px; }
  }
  @media (prefers-reduced-motion:no-preference) {
    html.desktop #overview .card { animation:arrive .21s ease-out; }
    @keyframes arrive { from { transform:translateY(5px); } }
    html.desktop .fill, .gauge div { transform-origin:left; animation:grow .3s ease-out; }
    #commands[open] { animation:appear .16s ease-out; }
    @keyframes grow { from { transform:scaleX(.3); opacity:.5; } }
  }
  @media (prefers-reduced-motion:reduce) { *, *::before, *::after { transition:none !important; animation:none !important; } }
  html.exporting :is(#navigation,#controls,#commands,#tip,#toast) { display:none !important; }
  @media print {
    #navigation,#controls,#commands,#tip,#toast,header,.filter,.share-choice,#overview,.iconbtn { display:none !important; }
  }
</style>
</head>
<body>
<div class="loading" id="loading">Reading agent logs…</div>
<main>
  <header>
    <svg class="cup" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 9h13v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5V9z"/><path d="M17 11h1.5a2.5 2.5 0 0 1 0 5H17"/><path d="M8 3c0 1.5 1 1.5 1 3M12 3c0 1.5 1 1.5 1 3"/></svg>
    <div>
      <h1>Usage report</h1>
      <div class="sub" id="generated"></div>
    </div>
    <div class="seg" id="views" role="group" aria-label="View"></div>
    <div class="grow"></div>
    <div class="seg" id="periods" role="group" aria-label="Period"></div>
    <div class="actions" id="actions"></div>
  </header>
  <nav id="navigation" aria-label="Workspace"></nav>
  <div id="controls" role="group" aria-label="Usage filters"></div>
  <div id="overview"></div>
  <label class="share-choice"><input type="checkbox" id="include-names"> Include project names in exports</label>
  <div class="filter" id="filter" hidden></div>
  <section class="tiles" id="tiles" aria-label="Totals"></section>
  <section class="card" id="project-bars" aria-labelledby="by-project-title">
    <div class="head">
      <h2 id="by-project-title">By project</h2>
      <div class="grow"></div>
      <div class="seg" id="metrics" role="group" aria-label="Measure"></div>
    </div>
    <div id="bars"></div>
  </section>
  <section class="card only-history" id="daily-card" aria-labelledby="daily-title">
    <div class="head">
      <h2 id="daily-title">Active time per day</h2>
      <div class="grow"></div>
      <span class="hint" id="daily-hint">Select a day to see just that day</span>
    </div>
    <div class="legend" id="legend"></div>
    <div id="daily"></div>
  </section>
  <section class="card only-projects" aria-labelledby="table-title">
    <div class="head">
      <h2 id="table-title">Projects</h2>
      <div class="grow"></div>
      <span class="hint">Select a project for its agents and models</span>
    </div>
    <div id="table"></div>
  </section>
  <section class="card only-history" id="by-agent-card" aria-labelledby="agents-title">
    <div class="head"><h2 id="agents-title">By agent</h2><div class="grow"></div><span class="hint" id="agents-hint"></span></div>
    <div id="agents"></div>
  </section>
  <footer id="footer"></footer>
</main>
<dialog id="commands" aria-label="Commands"></dialog>
<div class="tip" id="tip" role="tooltip"></div>
<div class="toast" id="toast" role="status" aria-live="polite"></div>
<script>
"use strict";
let DATA = /*BARISTA_REPORT_DATA*/null;
// Inside Barista's window (WKWebView on a Mac, WebView2 on Windows) the page is a view of live data:
// Barista sends the data and settings, and the page asks Barista to copy, export, or show a folder.
const MAC_HOST = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.barista;
const WIN_HOST = window.chrome && window.chrome.webview;
const EMBEDDED = !!(MAC_HOST || WIN_HOST);
const VIEWS = [["projects", "Projects"], ["history", "History"]];
function post(message) {
  if (MAC_HOST) MAC_HOST.postMessage(message);
  else if (WIN_HOST) WIN_HOST.postMessage(message);
}
if (MAC_HOST) document.documentElement.classList.add("embedded", "mac");
else if (WIN_HOST) document.documentElement.classList.add("embedded", "windows");
const SERIES = ["--s1", "--s2", "--s3", "--s4", "--s5", "--s6"];
const SVGNS = "http" + "://www.w3.org/2000/svg";
const METRICS = [["time", "Time"], ["tokens", "Tokens"], ["cost", "Cost"]];
const state = { sort: "activeSeconds", descending: true, includeNames: false, period: null, metric: "time", open: new Set(), day: null, view: EMBEDDED ? "projects" : null, menu: false };

function el(tag, attrs, children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs || {})) {
    if (key === "text") node.textContent = value;
    else if (key === "class") node.className = value;
    else if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else node.setAttribute(key, value);
  }
  for (const child of children || []) if (child) node.append(child);
  return node;
}
function svg(tag, attrs) {
  const node = document.createElementNS(SVGNS, tag);
  for (const [key, value] of Object.entries(attrs || {})) {
    if (key === "text") node.textContent = value; else node.setAttribute(key, value);
  }
  return node;
}
function duration(seconds) {
  seconds = Math.max(0, Math.round(seconds || 0));
  if (seconds >= 3600) return Math.floor(seconds / 3600) + "h " + Math.floor((seconds % 3600) / 60) + "m";
  if (seconds >= 60) return Math.floor(seconds / 60) + "m";
  return seconds > 0 ? "<1m" : "0m";
}
function tokens(value) {
  value = value || 0;
  if (value < 1000) return String(value);
  if (value < 1e6) return (value / 1e3).toFixed(1) + "K";
  if (value < 1e9) return (value / 1e6).toFixed(1) + "M";
  return (value / 1e9).toFixed(1) + "B";
}
function cost(value) {
  if (value === null || value === undefined) return "—";
  if (value > 0 && value < 0.01) return "<$0.01";
  // Whole dollars from $1,000 up, with thousands separators, so big totals fit their tiles.
  if (value >= 1000) return "~$" + Math.round(value).toLocaleString("en-US");
  return "~$" + value.toFixed(2);
}
function axisDuration(seconds) {
  if (seconds >= 3600 && seconds % 3600 === 0) return seconds / 3600 + "h";
  return duration(seconds);
}
// A project's color follows it everywhere: the period's top five get the categorical slots, the rest gray.
function projectColor(period, project) {
  const index = (period.projects || []).indexOf(project);
  return index >= 0 && index < 5 ? cssVar(SERIES[index]) : cssVar("--other");
}
// The same color for a project when a single day is showing: its place in the whole period.
function projectColorFor(p,period=colorPeriod()) {
  const index = (period.projects || []).slice(0,5).findIndex((q) => q.project === p.project && q.name === p.name);
  return index >= 0 && index < 5 ? cssVar(SERIES[index]) : cssVar("--other");
}
function plural(n, word) { return n + " " + word + (n === 1 ? "" : "s"); }
function agentName(id) { return { claude: "Claude Code", codex: "Codex", copilot: "Copilot CLI", grok: "Grok Build", cursor: "Cursor" }[id] || id; }
function cssVar(name) { return getComputedStyle(document.documentElement).getPropertyValue(name).trim(); }
function shortDate(iso) {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(y, m - 1, d).toLocaleDateString(undefined, { month: "short", day: "numeric" });
}

const tip = document.getElementById("tip");
function showTip(event, title, lines) {
  tip.replaceChildren(el("b", { text: title }), ...lines.map((line) => el("div", { class: "m", text: line })));
  tip.style.display = "block";
  const x = Math.min(event.clientX + 14, window.innerWidth - tip.offsetWidth - 8);
  const y = Math.min(event.clientY + 14, window.innerHeight - tip.offsetHeight - 8);
  tip.style.left = x + "px"; tip.style.top = y + "px";
}
function hideTip() { tip.style.display = "none"; }
function hover(node, title, lines) {
  node.addEventListener("mousemove", (e) => showTip(e, title, lines));
  node.addEventListener("mouseleave", hideTip);
}

// Right-click a number, name, or folder in Barista's window to copy it.
function copyable(node, text) { if (text !== undefined && text !== null && text !== "") node.dataset.copy = String(text); return node; }
const toast = document.getElementById("toast");
let toastTimer = null;
function showToast(text) {
  toast.textContent = text;
  toast.classList.add("show");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => toast.classList.remove("show"), 1400);
}
const FOLDER_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" aria-hidden="true"><path d="M3.5 7.5a2 2 0 0 1 2-2h4l2 2.5h7a2 2 0 0 1 2 2v7.5a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z"/></svg>';
function folderLabel() { return MAC_HOST ? "Show in Finder" : "Show in File Explorer"; }

let printing = null;
// Only the application supplies a desktop snapshot. Keep the standalone
// CLI report and exported documents independent of the machine's live state.
const SCREENS = [["dashboard","Dashboard"], ["sessions","Sessions"], ["agents","Agents"],
  ["usage","Usage"], ["limits","Limits"], ["spend","Spend"], ["models","Models"],
  ...VIEWS, ["prompts","Prompts"], ["health","Performance"]];
const workspace = { screen: null, private: false, project:"", agent:"", model:"", start:"", end:"",
  order: "totalTokens", reverse:true, range:"", compare:false };
function desktopEnabled() { return !!DATA?.desktop && !printing; }
function concealed() { return !!(DATA.privacy || DATA.desktop?.privacy || workspace.private); }
function clearSelection() {
  Object.assign(workspace, { range:"", compare:false, project:"", agent:"", model:"", start:"", end:"" });
  state.day = null; state.open.clear(); state.includeNames = false;
}
function selectedSource() {
  if (dailyIndex()) return DATA.periods.find(p => p.id === "all");
  return DATA.periods.find(p => p.id === state.period) || DATA.periods[0];
}
function totals(rows) {
  const result = {};
  for (const key of ["totalTokens","activeSeconds","sessions","requests","turns","cacheReadTokens",
    "cacheWriteTokens","inputTokens","outputTokens","unpricedTokens","estimatedCost"]) {
    const values = rows.map(row => row[key]).filter(Number.isFinite);
    result[key] = values.length ? values.reduce((sum,n) => sum+n, 0) : null;
  }
  return result;
}
// The index is local to the desktop. Its only identifiers are positions in
// the all-time projects, sessions and model arrays. Dates are host-local days.
function dailyIndex() {
  const index = desktopEnabled() && DATA.desktop.index;
  return index?.today && Array.isArray(index.rows) && Array.isArray(index.runs) &&
    DATA.periods.some(p => p.id === "all") ? index : null;
}
// Anonymous names follow the project, not its rank, so a filter stays on the project you chose.
const aliases = new Map();
function alias(p) {
  const key = p.project ?? "";
  if (!aliases.has(key)) aliases.set(key,aliases.size+1);
  return aliases.get(key);
}
function identity(p) {
  if (concealed()) return {name:"Project "+alias(p), project:"p"+alias(p), anonymous:true};
  return {name:p.name, project:p.project, anonymous:!!p.anonymous};
}
function shiftDay(day, n) {
  const date = new Date(day+"T00:00:00Z");
  date.setUTCDate(date.getUTCDate()+n);
  return Number.isFinite(date.getTime()) ? date.toISOString().slice(0,10) : "";
}
function dateRange(day) {
  const {today,starts} = dailyIndex();
  if (day) return [day,day];
  if (workspace.start || workspace.end) return [workspace.start,workspace.end || today];
  if (workspace.range === "yesterday") return [shiftDay(today,-1),shiftDay(today,-1)];
  if (workspace.range) return [shiftDay(today,1-Number(workspace.range)),today];
  return [starts[state.period] || "",today];
}
function previousPeriod() {
  const [start,end] = dateRange(state.day);
  if (!start || !end || end<start) return null;
  const days = 1 + Math.round((Date.parse(end)-Date.parse(start))/86400000);
  if (!Number.isFinite(days) || days < 1) return null;
  return indexedPeriod([shiftDay(start,-days),shiftDay(start,-1)],true);
}
function accumulator() {
  return {
    sessions:new Set(), runs:[], requests:0, turns:0, inputTokens:0, outputTokens:0,
    cacheReadTokens:0, cacheWriteTokens:0, unpricedTokens:0, totalTokens:0, estimatedCost:null
  };
}
function bucket(map,key) {
  if (!map.has(key)) map.set(key,accumulator());
  return map.get(key);
}
function countRow(b, row) {
  // See usage/desktop.rs. A session may span several dates, models or projects.
  const [,,,,session,input,output,read,write,requests,turns,estimate] = row;
  b.sessions.add(session);
  b.inputTokens+=input; b.outputTokens+=output; b.cacheReadTokens+=read; b.cacheWriteTokens+=write;
  b.requests+=requests; b.turns+=turns;
  const tokens = input+output+read+write;
  b.totalTokens+=tokens;
  if (estimate == null) b.unpricedTokens+=tokens;
  else b.estimatedCost=(b.estimatedCost ?? 0)+estimate;
}
// Active seconds per day. Matches the host's fifteen-minute rule, joining overlapping projects once.
// Runs are split at midnight, so a short gap across it is shared between the two days.
function timeline(runs) {
  const days = new Map();
  const add = (date,n) => { if (n>0) days.set(date,(days.get(date) || 0)+n); };
  let end=null, last="";
  for (const [a,z,date] of runs.sort((l,r)=>l[0]-r[0])) {
    if (end != null && a>end && a-end<=900) {
      const [y,m,d] = date.split("-").map(Number);
      const split = date===last ? end : Math.min(a,Math.max(end,new Date(y,m-1,d).getTime()/1000));
      add(last,split-end);
      add(date,a-split);
    }
    if (end == null || a>end) { end=a; last=date; }
    if (z>end) { add(date,z-end); end=z; last=date; }
  }
  return days;
}
function summarize(b, time) {
  const {sessions,runs,...values} = b;
  return {...values,sessions:sessions.size, activeSeconds:workspace.model ? null : time ?? null};
}
function indexedPeriod([start,end], summaryOnly=false) {
  const index = dailyIndex();
  const source = selectedSource();
  const all = accumulator();
  const projects = new Map(), days = new Map(), agents = new Map(), models = new Map();
  const identities = source.projects.map(identity);
  const selected = workspace.project ? identities.findIndex(p=>projectKey(p)===workspace.project) : null;
  const inside = date => date>=start && date<=end;
  // A run just outside the range can join one inside it.
  const near = [start && shiftDay(start,-1),shiftDay(end,1)];
  function groups([i,date,agent],model,run=false) {
    if (!identities[i] || (selected!=null && selected!==i) || !(run ? date>=near[0] && date<=near[1] : inside(date)) ||
        (workspace.agent && workspace.agent!==agent) || (workspace.model && model!==workspace.model)) return [];
    if (summaryOnly) return [all];
    if (!projects.has(i)) projects.set(i, {total:accumulator(),agents:new Map(),models:new Map(),days:new Map()});
    const p = projects.get(i);
    const result=[all,p.total,bucket(agents,agent),bucket(p.agents,agent)];
    if (inside(date)) {
      const dates=[bucket(p.days,date),bucket(days,date)];
      if (!run) result.push(...dates);
    }
    if (model) {
      const key=JSON.stringify([agent,model]);
      result.push(bucket(p.models,key),bucket(models,key));
    }
    return result;
  }
  const hide=concealed();
  for (const row of index.rows) {
    const model = hide || row[3]==null ? null : index.models[row[3]];
    for (const b of groups(row,model)) countRow(b,row);
  }
  if (!workspace.model) for (const run of index.runs) {
    const interval=[run[3],run[4],run[1]];
    for (const b of groups(run,null,true)) b.runs.push(interval);
  }
  const active = b => {
    let time=0;
    for (const [date,seconds] of timeline(b.runs)) if (inside(date)) time+=seconds;
    return time;
  };
  const used = p => p.sessions || p.activeSeconds || p.totalTokens;
  const label = start===end ? start : (start || "Start")+" to "+end;
  const result={id:state.period,label,...summarize(all,active(all))};
  if (summaryOnly) return result;
  const byAgent = map=>Array.from(map,([agent,b])=>({agent,name:agentName(agent),...summarize(b,active(b))})).filter(a=>used(a) || a.requests || a.turns);
  const byModel = map=>Array.from(map,([key,b])=>{
    const [agent,model]=JSON.parse(key);
    return {agent,model,...summarize(b)};
  }).sort((a,b)=>b.totalTokens-a.totalTokens || b.turns-a.turns);
  const byDay = (map,whole)=>{
    const times=timeline(whole.runs);
    return Array.from(map,([date,b])=>({date,...summarize(b,times.get(date) || 0)})).sort((a,b)=>a.date.localeCompare(b.date));
  };
  result.projects = Array.from(projects, ([i,p])=>({
    ...identities[i], ...summarize(p.total,active(p.total)), agents:byAgent(p.agents), models:byModel(p.models), days:byDay(p.days,p.total)
  })).filter(used).sort((a,b)=>b.activeSeconds-a.activeSeconds || b.totalTokens-a.totalTokens);
  result.agents=byAgent(agents);
  result.models=byModel(models);
  result.days=byDay(days,all);
  return result;
}
function desktopPeriod() {
  if (dailyIndex()) return indexedPeriod(dateRange());
  const source = selectedSource();
  const byDate = workspace.start || workspace.end;
  const hidden = concealed();
  const narrowed = byDate || workspace.project || workspace.agent || workspace.model;
  if (!narrowed && !hidden) return source;
  const projects = [];
  for (const [i, p] of (source.projects || []).entries()) {
    const info = identity(p,i);
    if (workspace.project && projectKey(info) !== workspace.project) continue;
    if (byDate) {
      const days = (p.days || []).filter(d => (!workspace.start || d.date >= workspace.start) && (!workspace.end || d.date <= workspace.end));
      if (days.length) projects.push({...info,...totals(days),days,dayOnly:true,agents:[],models:[]});
      continue;
    }
    const models = (p.models || []).filter(m => (!workspace.agent || m.agent === workspace.agent) && (!workspace.model || m.model === workspace.model));
    const agents = (p.agents || []).filter(a => !workspace.agent || a.agent === workspace.agent);
    const rows = workspace.model ? models : workspace.agent ? agents : [p];
    if (!rows.length) continue;
    const values = totals(rows);
    if (workspace.model) values.activeSeconds = null;
    projects.push({...info,...values,models:hidden ? [] : models,agents:hidden || workspace.model ? [] : agents,
      days:workspace.agent || workspace.model ? [] : (p.days || [])});
  }
  let agents = [];
  if (!byDate && !workspace.model) {
    const rows = workspace.project ? projects.flatMap(p => p.agents) : source.agents || [];
    agents = rows.filter(a => !workspace.agent || a.agent === workspace.agent).map(a =>
      hidden ? {...totals([a]), agent:a.agent, name:agentName(a.agent), models:[]} : a);
  }
  const summary = totals(narrowed ? projects : [source]);
  if (workspace.agent && !workspace.project && !workspace.model && !byDate) {
    summary.totalTokens = totals(agents).totalTokens;
    summary.estimatedCost = totals(agents).estimatedCost;
  }
  if (!workspace.project && !workspace.model && !byDate) summary.sessions = totals(agents).sessions;
  if (workspace.model && projects.length > 1) summary.sessions = null;
  const label = byDate ? source.label + " · " + [workspace.start || "Start", workspace.end || "Today"].join(" to ") : source.label;
  return { id:source.id, label, dayOnly:!!byDate, projects, agents, ...summary };
}
function projectKey(project) { return project.project === null ? "no-folder" : "path:" + project.project; }
function switchScreen(id) {
  if (!SCREENS.some(([key]) => key === id)) return;
  workspace.screen = id;
  if (id === "spend") state.metric = "cost";
  if (workspace.model && state.metric === "time") state.metric = "tokens";
  if (id === "models" && state.metric === "time") state.metric = "tokens";
  if (id === "history" && !dailyIndex() && (workspace.agent || workspace.model)) clearSelection();
  render();
}
function modelTitle(id) {
  const fields = String(id).toLowerCase().replace(/^(anthropic|openai)\//, "").split("-");
  const family = fields.shift();
  if (!fields.length || !["claude","gpt"].includes(family)) return id;
  let stamp = "";
  if (/^\d{8}$/.test(fields.at(-1))) stamp = " · " + fields.pop();
  else if (fields.length > 3 && /^\d{4}-\d{2}-\d{2}$/.test(fields.slice(-3).join("-"))) stamp = " · " + fields.splice(-3).join("-");
  const i = fields.findIndex(f => /^\d+$/.test(f));
  if (i >= 0 && /^\d{1,2}$/.test(fields[i+1])) fields[i] += "." + fields.splice(i+1, 1)[0];
  const prefix = family === "claude" ? "Claude " : /^\d/.test(fields[0]) ? "GPT-" : "GPT ";
  return prefix + fields.map(f => f.replace(/^[a-z]/, letter => letter.toUpperCase())).join(" ") + stamp;
}
function rowsForModels(period) {
  if (period.models) return period.models;
  const groups = new Map();
  for (const project of period.projects || []) {
    for (const row of project.models || []) {
      const key = JSON.stringify([row.agent,row.model]);
      if (!groups.has(key)) groups.set(key,[]);
      groups.get(key).push(row);
    }
  }
  return Array.from(groups.values(), rows => ({...totals(rows),model:rows[0].model,agent:rows[0].agent}));
}
function sortRows(rows, key=workspace.order, reverse=workspace.reverse) {
  return [...rows].sort((a,b) => {
    if (a[key] == null || b[key] == null) return Number(a[key] == null) - Number(b[key] == null);
    return (reverse ? -1 : 1) * (typeof a[key] === "number" ? a[key]-b[key] : String(a[key]).localeCompare(String(b[key])));
  });
}
function rowsForHistory(period) {
  const groups = new Map();
  for (const p of period.projects || []) for (const d of p.days || []) {
    if (!groups.has(d.date)) groups.set(d.date,[]);
    groups.get(d.date).push(d);
  }
  if (period.days) return period.days.map(d=>({...d,projects:groups.get(d.date)?.length || 0}));
  return Array.from(groups, ([date,rows]) => ({date,...totals(rows),projects:rows.length}));
}

function action(text, onclick, cls="btn") { return el("button",{type:"button", class:cls,text,onclick}); }
function panel(title, elements, jump) {
  const children = [el("h2",{text:title}),el("div",{class:"grow"})];
  if (jump) children.push(action("View " + (SCREENS.find(([id])=>id===jump)?.[1] || jump), () => switchScreen(jump), "linkbtn"));
  return el("section",{class:"card"}, [el("div",{class:"head"},children),...elements]);
}
function hint(text) { return el("span",{class:"hint",text}); }
function empty(text) { return el("div",{class:"empty",text}); }
function stamp(date) {
  if (date == null) return "Unavailable";
  const value = new Date(typeof date === "number" && date < 1e12 ? date * 1000 : date);
  return Number.isNaN(value.getTime()) ? "Unavailable" : value.toLocaleString();
}
function meter(percent, caption) {
  const fill = el("div");
  fill.style.width = Math.max(0, Math.min(100, percent)) + "%";
  return el("div",{class:"gauge",role:"img","aria-label":caption},[fill]);
}
function line(title, detail, trailing) {
  return el("div",{class:"stat"},[
    el("div",{},[el("strong",{text:title}),el("div",{class:"hint",text:detail})]),
    trailing
  ]);
}
// Build large tables incrementally, after sorting the complete selection.
// While new data is drawn, tables keep the rows you asked for and the filter you're using stays open.
const shownRows = new Map();
let refreshing = false;
function focusedControl() {
  const node = document.activeElement;
  if (!node || !["BUTTON","SELECT","INPUT"].includes(node.tagName)) return null;
  const name = n => n.getAttribute("aria-label") || n.textContent;
  const peers = () => [...document.querySelectorAll(node.tagName.toLowerCase())].filter(n => name(n) === name(node));
  const index = peers().indexOf(node);
  return () => { if (!node.isConnected) peers()[index]?.focus({preventScroll:true}); };
}
function populate(rows, append, table) {
  const step = desktopEnabled() ? 100 : Math.max(1,rows.length);
  let offset = 0;
  const key = workspace.screen + "|" + table;
  const wanted = refreshing && shownRows.get(key) || step;
  const more = action("Show more",next,"linkbtn");
  function next() {
    for (const row of rows.slice(offset,offset+step)) append(row);
    offset+=step;
    shownRows.set(key,offset);
    if (offset>=rows.length) more.remove();
    else more.textContent="Show next "+Math.min(rows.length-offset,step)+" of "+(rows.length-offset)+" remaining";
  }
  do { next(); } while (offset<wanted && offset<rows.length);
  return offset<rows.length ? more : null;
}
function matrix(rows, columns, select) {
  if (!rows.length) return empty("No activity for these filters.");
  const header = columns.map(([key,title],i) => {
    const active = key === workspace.order;
    const button = action(title + (active ? workspace.reverse ? " ↓" : " ↑" : ""), () => {
      workspace.reverse = active ? !workspace.reverse : i !== 0;
      workspace.order = key;
      render();
    },"sort");
    return el("th",{class:i ? "n" : "", "aria-sort":active ? workspace.reverse ? "descending" : "ascending" : "none"},[button]);
  });
  const body = el("tbody");
  const sorted = columns.some(([key])=>key===workspace.order) ? sortRows(rows) : rows;
  const more = populate(sorted,row => body.append(el("tr",{},columns.map(([key,title,format],i) => {
    const value = row[key] == null ? "Unavailable" : format ? format(row[key]) : String(row[key]);
    return el("td",{class:i ? "n" : ""},[i===0 && select ? action(value,()=>select(row),"linkbtn") : el("span",{text:value})]);
  }))),columns[0][1]);
  return el("div",{class:"scroll"},[el("table",{},[el("thead",{},[el("tr",{},header)]),body]),more]);
}
function sessionPanel(summary) {
  const {sessions=[], awake} = DATA.desktop;
  const items = sessions.slice(0,summary ? 5 : sessions.length).map((s,i) => {
    const name = concealed() ? "Session " + (i+1) : s.title || "Untitled session";
    const detail = (concealed() ? "Task" : s.source || "Task") + " · Started " + stamp(s.startedAt) + (s.expiresAt ? " · Ends " + stamp(s.expiresAt) : "");
    const percent = Math.round(s.progress * 100);
    return line(name,detail, Number.isFinite(s.progress) ? el("div",{class:"progress"}, [
      hint(percent+"%"),meter(percent,percent+"% complete")]) : hint("Running"));
  });
  return panel((awake ? "Awake" : "Can sleep")+" · "+plural(sessions.length,"session"),
    items.length ? items : [hint("No active sessions at the last refresh.")], summary ? "sessions" : null);
}
function healthPanel(summary) {
  const {health={},capacity={}} = DATA.desktop;
  const {memory, power, loadAverage=[], cores} = health;
  const rows = [];
  const gb = value => (value/1073741824).toFixed(1)+" GiB";
  rows.push(line("Agent capacity", "Estimated concurrency",el("b",{text:capacity.agents ?? "Unavailable"})));
  if (memory?.totalBytes > 0 && Number.isFinite(memory.usedBytes)) {
    const used = memory.usedBytes/memory.totalBytes*100;
    rows.push(line("Memory",gb(memory.usedBytes)+" used of "+gb(memory.totalBytes),
      meter(used,Math.round(used)+"% memory used")));
  }
  if (!summary) {
    rows.push(line("Processor", cores ? plural(cores,"logical core") : "Core count unavailable",
      hint(Number.isFinite(health.cpuPercent) ? Math.round(health.cpuPercent)+"% busy" : "Utilization unavailable")));
    if (loadAverage?.length) rows.push(line("System load","1, 5 and 15 minutes", hint(loadAverage.join(" · "))));
    rows.push(line("Power",power?.onBattery == null ? "Source unavailable" : power.onBattery ? "On battery" : "Plugged in",
      hint(power?.batteryPercent == null ? "" : power.batteryPercent+"%")));
    rows.push(line("Thermal pressure",health.thermal || "Unavailable"));
    if (capacity.limits?.length) rows.push(line("Constraints",capacity.limits.join(", ")));
    if (capacity.unknowns?.length) rows.push(line("Missing signals",capacity.unknowns.join(", ")));
  }
  return panel("System health",rows,summary ? "health" : null);
}
function limitsPanel(summary) {
  const rows = [];
  for (const plan of DATA.limits || []) {
    const name = plan.name || agentName(plan.agent);
    if (!plan.available || !plan.windows?.length) {
      if (!summary) rows.push(line(name,"No limits reported"));
      continue;
    }
    for (const w of plan.windows) {
      if (!Number.isFinite(w.usedPercent)) continue;
      const left = Math.max(0,Math.round(100-w.usedPercent))+"% left";
      const reset = w.resetsAt ? "Resets " + stamp(w.resetsAt) : "Reset unavailable";
      rows.push(line(name+" · "+w.label,reset+(w.limitAt ? " · Projected exhaustion "+stamp(w.limitAt) : ""),
        el("div",{class:"progress"},[hint(left),meter(w.usedPercent,Math.round(w.usedPercent)+"% used")])));
    }
  }
  return panel("Plan limits", rows.length ? rows : [hint("No current plan windows.")],summary ? "limits" : null);
}
// Prompt text is read only when this screen opens. It never joins DATA, so no export can include it.
const promptLog = { revision:0, rows:null, more:false, loading:false, failed:false, search:"", agent:"" };
function forgetPrompts() { Object.assign(promptLog,{rows:null,more:false,loading:false,failed:false,search:"",agent:""}); }
function loadPrompts() {
  if (concealed()) return;
  promptLog.loading = true;
  post({cmd:"prompts"});
}
function matchingPrompts() {
  const text = promptLog.search.trim().toLowerCase();
  return (promptLog.rows || []).filter(p => (!promptLog.agent || p.agent === promptLog.agent) &&
    (!text || p.text.toLowerCase().includes(text) || (p.project || "").toLowerCase().includes(text)));
}
function receivePrompts(message) {
  promptLog.loading = false;
  if (concealed()) { forgetPrompts(); return; }
  // Read before saved prompts were cleared: read again.
  const revision = message.revision || 0;
  // A failed read has no revision and nothing to show: wait for Refresh instead of asking again.
  if (!message.failed && revision < Math.max(promptLog.revision, DATA.desktop?.prompts || 0)) {
    if (!promptLog.rows) loadPrompts();
    return;
  }
  promptLog.revision = Math.max(promptLog.revision, revision);
  promptLog.rows = Array.isArray(message.rows) ? message.rows.filter(p => typeof p?.text === "string") : [];
  promptLog.more = !!message.more;
  promptLog.failed = !!message.failed;
  if (workspace.screen === "prompts" && desktopEnabled()) {
    const refocus = focusedControl();
    render();
    refocus?.();
  }
}
function promptsPanel() {
  if (concealed()) return panel("Prompts",[hint("Prompts are hidden in privacy mode.")]);
  if (!promptLog.rows && !promptLog.loading) loadPrompts();
  const list = el("div",{id:"prompt-list"});
  const count = el("span",{class:"hint",role:"status"});
  const show = () => {
    const rows = matchingPrompts();
    list.replaceChildren();
    const more = populate(rows, p => list.append(el("details",{class:"prompt"},[
      el("summary",{},[el("span",{class:"hint",text:[stamp(p.date),agentName(p.agent),p.project].filter(Boolean).join(" · ")}),
        el("span",{class:"first",text:p.text})]),
      el("pre",{text:p.text}),
      action("Copy",()=>post({cmd:"copy",text:p.text}))])),"prompts");
    if (more) list.append(more);
    if (!rows.length) list.append(empty(promptLog.loading ? "Reading your agents’ logs…" :
      promptLog.failed ? "Could not read prompts. Choose Refresh to try again." :
      promptLog.rows?.length ? "Nothing matches." : "No prompts in the last 30 days."));
    count.textContent = promptLog.rows ? plural(rows.length,"prompt") + (promptLog.more ? " · newest shown" : "") : "";
  };
  const search = el("input",{type:"search",id:"prompt-search",placeholder:"Search prompts or projects","aria-label":"Search prompts or projects",
    oninput:event=>{promptLog.search=event.target.value;show();}});
  search.value = promptLog.search;
  const agents = el("select",{"aria-label":"Agent",onchange:event=>{promptLog.agent=event.target.value;show();}},
    [["","All agents"],...[...new Set((promptLog.rows || []).map(p=>p.agent))].sort().map(id=>[id,agentName(id)])].map(([value,text])=>{
      const option = el("option",{value,text});
      option.selected = value === promptLog.agent;
      return option;
    }));
  show();
  return panel("Prompts",[
    el("div",{class:"prompt-tools"},[search,agents,action("Refresh",()=>{loadPrompts();}),count]),
    hint("From the last 30 days of Claude Code and Codex logs, plus prompts you chose to save in Settings. They stay on this computer."),
    list]);
}
function chooseFilter(title, key, choices) {
  const select = el("select",{"aria-label":title},[el("option",{text:title,value:""})]);
  choices.forEach(([id,label],i) => {
    const option = el("option",{value:i+1,text:label});
    option.selected = workspace[key] === id;
    select.append(option);
  });
  select.addEventListener("change", () => {
    workspace[key] = select.value ? choices[Number(select.value)-1][0] : "";
    state.day = null; state.open.clear(); state.includeNames = false;
    if (key === "model" && workspace.model && state.metric === "time") state.metric = "tokens";
    render();
  });
  return select;
}
function renderControls() {
  const source = selectedSource();
  const root = document.getElementById("controls");
  const fields = [];
  fields.push(chooseFilter("All projects","project",(source.projects || []).map((p,i) => [
    projectKey(identity(p,i)),identity(p,i).name
  ])));
  if (dailyIndex() || (!workspace.start && !workspace.end && !state.day && workspace.screen !== "history")) {
    fields.push(chooseFilter("All agents","agent",(source.agents || []).map(a => [a.agent,a.name])));
    const models = dailyIndex() ? [...dailyIndex().models].sort() : Array.from(new Set((source.projects || []).flatMap(p => (p.models || []).map(m => m.model)))).sort();
    if (!concealed() && models.length) fields.push(chooseFilter("All models","model",models.map(m => [m,modelTitle(m)])));
  }
  if ((dailyIndex() || (!workspace.agent && !workspace.model)) && !state.day) {
    const [from,through] = dailyIndex() ? dateRange() : [workspace.start,workspace.end];
    for (const [key,title,value] of [["start","From",from],["end","Through",through]]) {
      const field = el("input",{type:"date", value, "aria-label":title, onchange:event=>{
        workspace.start = from;
        workspace.end = through;
        workspace[key] = event.target.value;
        workspace.range = "";
        if (workspace.start && workspace.end && workspace.start>workspace.end) {
          workspace[key==="start" ? "end" : "start"] = workspace[key];
        }
        state.includeNames=false;
        render();
      }});
      fields.push(el("label",{},[document.createTextNode(title+" "),field]));
    }
  }
  if (dailyIndex() && dateRange(state.day)[0]) {
    const compare = action("Compare previous",()=>{workspace.compare=!workspace.compare;render();});
    compare.setAttribute("aria-pressed",String(workspace.compare));
    fields.push(compare);
  }
  fields.push(action("Clear filters",()=>{clearSelection();render();},"linkbtn"));
  root.replaceChildren(...fields);
}
function renderWorkspace(period) {
  const html = document.documentElement;
  const enabled = desktopEnabled();
  const wasEnabled = html.classList.contains("desktop");
  html.classList.toggle("desktop",enabled);
  const page = document.getElementById("overview");
  const nav = document.getElementById("navigation");
  const controls = document.getElementById("controls");
  const check = document.getElementById("include-names");
  if (!enabled) {
    if (wasEnabled) {
      page.replaceChildren(); nav.replaceChildren(); controls.replaceChildren();
      document.getElementById("commands").close();
      delete html.dataset.screen;
    }
    check.disabled = !!DATA.privacy;
    check.checked = state.includeNames && !check.disabled;
    return;
  }
  const d = DATA.desktop;
  if (!workspace.screen) {
    const requested = d.view || (EMBEDDED ? state.view : null);
    workspace.screen = SCREENS.some(([id])=>id===requested) ? requested : "dashboard";
  }
  const screen = workspace.screen;
  html.dataset.screen = screen;
  html.dataset.view = screen === "history" ? "history" : "projects";
  const stats = ["usage","models","projects","spend","history","dashboard"].includes(screen);
  html.classList.toggle("monitoring",!stats);
  check.disabled = concealed();
  check.checked = !check.disabled && state.includeNames;
  const jump = action("Search   Ctrl K",openCommands);
  const privacy = action(concealed() ? "Privacy on" : "Privacy", () => {
    workspace.private = !workspace.private; forgetPrompts(); clearSelection(); hideTip(); render();
  });
  privacy.disabled = !!(DATA.privacy || d.privacy);
  privacy.setAttribute("aria-pressed",String(concealed()));
  nav.replaceChildren(...SCREENS.map(([id,label]) => {
    const item = action(label,()=>switchScreen(id));
    if (id === screen) item.setAttribute("aria-current","page");
    return item;
  }),jump,privacy);
  const choosing = refreshing && document.activeElement && controls.contains(document.activeElement);
  if (!stats) controls.replaceChildren(); else if (!choosing) renderControls();
  const parts = [];
  if (screen === "dashboard") parts.push(sessionPanel(true),healthPanel(true),limitsPanel(true));
  if (screen === "sessions") parts.push(sessionPanel(false));
  if (screen === "health") parts.push(healthPanel(false));
  if (screen === "limits") parts.push(limitsPanel(false));
  if (screen === "agents") {
    const status = value => value === true ? "Connected" : value === false ? "Missing" : value ?? "Unknown";
    const agents = (d.agents || []).map(a => line(a.name,"Hooks · "+status(a.hooks),hint("MCP · "+status(a.mcp))));
    parts.push(panel("Agent connections",agents.length ? agents : [empty("No connections reported.")]));
  }
  if (screen === "history") {
    parts.push(panel("Daily activity", [hint("Select a date to filter projects."),
      matrix(rowsForHistory(basePeriod()),[["date","Date"],["projects","Projects"],["activeSeconds","Time",duration],
        ["totalTokens","Tokens",tokens],["estimatedCost","API estimate",cost]], row=>selectDay(row.date))]));
  }
  if (["usage","models","spend"].includes(screen)) {
    const models = rowsForModels(period);
    const caption = concealed() ? "Model names are hidden in privacy mode." : period.dayOnly ?
      "Model totals are available for whole periods. Clear date filters to show them." : null;
    if (screen === "usage" && !period.dayOnly && (!workspace.model || dailyIndex())) {
      parts.push(panel("Consumption by agent",[matrix(period.agents || [],[["name","Agent"],["sessions","Sessions"],
        ["inputTokens","Input",tokens],["outputTokens","Output",tokens],["cacheReadTokens","Cache reads",tokens],
        ["cacheWriteTokens","Cache writes",tokens],["totalTokens","Total",tokens]],row=>{
          workspace.agent = row.agent; switchScreen("projects");
        })]));
    }
    parts.push(panel(screen === "spend" ? "API list price estimates" : "Model usage", caption ? [hint(caption)] : [
      hint("Subscription charges are separate. Choose a model to see its projects."),
      matrix(models,[["model","Model",modelTitle],["agent","Agent",agentName],["totalTokens","Tokens",tokens],
        ["unpricedTokens","Unpriced",tokens],["estimatedCost","API estimate",cost]],row=>{
        workspace.agent=row.agent;workspace.model=row.model;state.metric="tokens";switchScreen("projects");
      })]));
  }
  if (screen === "prompts") {
    // New usage data doesn't change prompts: leave the search box and open rows alone.
    if (refreshing && document.getElementById("prompt-search")) return;
    parts.push(promptsPanel());
  }
  page.replaceChildren(...parts);
}

function openCommands() {
  if (!desktopEnabled()) return;
  const dialog = document.getElementById("commands");
  const input = el("input",{type:"search", placeholder:"Find a page or command", "aria-label":"Search commands"});
  const list = el("div");
  function refresh() {
    const commands = SCREENS.map(([id,label])=>[label,()=>switchScreen(id)]);
    commands.push(["Clear filters",()=>{clearSelection();render();}]);
    for (const [key,label] of METRICS) commands.push(["Show "+label.toLowerCase(),()=>{
      state.metric=key;switchScreen("projects");
    }]);
    const results = commands.filter(([label])=>label.toLowerCase().includes(input.value.toLowerCase()));
    list.replaceChildren(...results.map(([title,run])=>action(title,()=>{dialog.close();run();})));
    if (!results.length) list.append(hint("No matches"));
  }
  input.addEventListener("input",refresh);
  input.addEventListener("keydown",e=>{if (e.key==="Enter") { e.preventDefault(); list.querySelector("button")?.click(); }});
  dialog.replaceChildren(input,list,action("Close",()=>dialog.close(),"linkbtn"));
  refresh();
  dialog.showModal();
  input.focus();
}
document.addEventListener("keydown",event=>{
  if (!desktopEnabled() || (!event.ctrlKey && !event.metaKey) || event.key.toLowerCase()!=="k") return;
  event.preventDefault();
  if (!document.getElementById("commands").open) openCommands();
});


document.addEventListener("change", event => {
  if (event.target.id === "include-names") state.includeNames = event.target.checked;
});
// The selected projection is immutable for the duration of one render.
let rendering = null;
function basePeriod() {
  if (rendering) return rendering;
  if (printing) return printing;
  if (desktopEnabled()) return desktopPeriod();
  return DATA.periods.find(p => p.id === state.period) || DATA.periods[0];
}
// The selected period, or just the selected day of it: each project's day totals (sessions and
// requests aren't kept per day).
function currentPeriod() {
  const period = basePeriod();
  if (printing || !state.day) return period;
  if (dailyIndex()) return indexedPeriod(dateRange(state.day));
  const projects = (period.projects || []).map((p) => {
    const day = (p.days || []).find((d) => d.date === state.day);
    if (!day || !(day.activeSeconds > 0 || day.totalTokens > 0)) return null;
    return { project: p.project, name: p.name, anonymous:!!p.anonymous, activeSeconds: day.activeSeconds, totalTokens: day.totalTokens, estimatedCost: day.estimatedCost,
      sessions: null, requests: null, turns: 0, agents: [], models: [], days: [day], dayOnly: true };
  }).filter(Boolean).sort((a, b) => b.activeSeconds - a.activeSeconds || b.totalTokens - a.totalTokens);
  const sum = (key) => projects.reduce((n, p) => n + (p[key] || 0), 0);
  return { id: period.id, label: period.label, projects, agents: [], dayOnly: true,
    activeSeconds: sum("activeSeconds"), totalTokens: sum("totalTokens"), estimatedCost: sum("estimatedCost") };
}
function colorPeriod() { return basePeriod(); }
function projectDetail(p) {
  const parts = p.activeSeconds == null ? [] : [duration(p.activeSeconds) + " active"];
  if (p.sessions !== null && p.sessions !== undefined) parts.push(plural(p.sessions, "session"));
  if (p.turns) parts.push(plural(p.turns, "Cursor turn"));
  if (p.totalTokens) parts.push(tokens(p.totalTokens) + " tokens", cost(p.estimatedCost));
  return parts;
}

function setPeriod(id, fromHost) {
  if (!DATA.periods.some((p) => p.id === id) || (id === state.period && !workspace.start && !workspace.end && !workspace.range && !state.day)) return;
  if (dailyIndex()) {workspace.start="";workspace.end="";workspace.range="";state.includeNames=false;}
  else if (desktopEnabled()) clearSelection();
  state.period = id; state.open.clear(); state.day = null;
  if (!fromHost) post({ cmd: "period", id });
  render();
}
function setView(id) {
  if (SCREENS.some(([key]) => key === id)) {
    workspace.screen = id;
    if (desktopEnabled()) { switchScreen(id); return; }
  }
  if (!VIEWS.some(([v]) => v === id)) return;
  state.view = id;
  document.documentElement.dataset.view = id;
  render();
}
function renderPeriods() {
  const root = document.getElementById("periods");
  root.replaceChildren(...DATA.periods.map((p) => el("button", {
    type: "button", text: p.label, "aria-pressed": String(p.id === state.period && (!dailyIndex() || !(workspace.range || workspace.start || workspace.end))),
    onclick: () => setPeriod(p.id),
  })));
  if (dailyIndex()) {
    for (const range of ["yesterday","7","30","90"]) {
      const button = action(range==="yesterday" ? "Yesterday" : range+" days",()=>{
        Object.assign(workspace,{range,start:"",end:""});
        state.day=null; state.includeNames=false; state.open.clear();
        render();
      },"");
      button.setAttribute("aria-pressed",String(workspace.range===range));
      root.append(button);
    }
  }
  const metrics = document.getElementById("metrics");
  metrics.replaceChildren(...METRICS.filter(([id])=>!desktopEnabled() || !workspace.model || id!=="time").map(([id, label]) => el("button", {
    type: "button", text: label, "aria-pressed": String(id === state.metric),
    onclick: () => { state.metric = id; render(); },
  })));
  if (EMBEDDED) {
    document.getElementById("views").replaceChildren(...VIEWS.map(([id, label]) => el("button", {
      type: "button", text: label, "aria-pressed": String(id === state.view),
      onclick: () => { setView(id); post({ cmd: "view", id }); },
    })));
  }
  renderActions();
  renderFilter();
}
function renderActions() {
  const root = document.getElementById("actions");
  if (MAC_HOST) { root.replaceChildren(); return; } // The Mac window's toolbar has Export and Share.
  if (!WIN_HOST) {
    root.replaceChildren(el("button", { class: "btn", type: "button", text: "Download CSV", onclick: () => downloadCsv() }));
    return;
  }
  const button = el("button", { class: "btn", type: "button", text: "Export \u25BE", "aria-haspopup": "menu", "aria-expanded": String(state.menu),
    onclick: (event) => { event.stopPropagation(); state.menu = !state.menu; renderActions(); } });
  const children = [button];
  if (state.menu) {
    const choose = (format) => () => { state.menu = false; renderActions(); exportAs(format); };
    const menu = el("div", { class: "menu", role: "menu" }, [
      el("button", { type: "button", role: "menuitem", text: "Save as CSV\u2026", onclick: choose("csv") }),
      el("button", { type: "button", role: "menuitem", text: "Save as web page\u2026", onclick: choose("html") }),
      el("button", { type: "button", role: "menuitem", text: "Save as PDF\u2026", onclick: choose("pdf") }),
      el("button", { type: "button", role: "menuitem", text: "Open in browser", onclick: choose("browser") }),
    ]);
    children.push(menu);
    requestAnimationFrame(() => { const first = menu.querySelector("button"); if (first) first.focus(); });
  }
  root.replaceChildren(...children);
}
document.addEventListener("click", () => { if (state.menu) { state.menu = false; renderActions(); } });
function renderFilter() {
  const root = document.getElementById("filter");
  if (!state.day) { root.hidden = true; root.replaceChildren(); return; }
  root.hidden = false;
  root.replaceChildren(
    el("span", {}, [document.createTextNode("Showing "), el("b", { text: longDate(state.day) }), document.createTextNode(dailyIndex() ? " only." : " only. Sessions and requests aren\u2019t counted per day.")]),
    el("button", { class: "linkbtn", type: "button", text: "Show the whole period", onclick: () => selectDay(null) }),
  );
}
function selectDay(date) {
  state.includeNames = false;
  state.day = state.day === date ? null : date;
  state.open.clear();
  render();
}
function longDate(iso) {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(y, m - 1, d).toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" });
}

function renderTiles(period) {
  const projects = period.projects || [];
  const sessions = period.sessions ?? (period.agents || []).reduce((n, a) => n + (a.sessions || 0), 0);
  const known = projects.filter((p) => p.project !== null).length;
  const tiles = [
    ["Active time", period.activeSeconds == null ? "Unavailable" : duration(period.activeSeconds), workspace.model && dailyIndex() ? "Time is tracked per agent" : period.dayOnly || (desktopEnabled() && !dailyIndex() && workspace.agent) ? "Sum across projects" : "With an agent working or you replying"],
    ["Projects", String(known), projects.length > known ? "plus activity with no folder" : "Grouped by Git repository"],
    ["Sessions", period.dayOnly || period.sessions === null ? "Unavailable" : String(sessions), period.dayOnly ? "Counted per period, not per day" : "Across your coding agents"],
    ["Tokens", tokens(period.totalTokens), "Input, output, and cache"],
    ["Estimated cost", cost(period.estimatedCost), "At API list prices, not your plan"],
  ];
  if (dailyIndex() && workspace.compare) {
    const previous=previousPeriod();
    if (previous) {
      const values=[previous.activeSeconds,null,previous.sessions,previous.totalTokens,previous.estimatedCost];
      const current=[period.activeSeconds,null,sessions,period.totalTokens,period.estimatedCost];
      const formats=[duration,String,String,tokens,cost];
      tiles.forEach((tile,i)=>{
        if (values[i]==null || current[i]==null) return;
        const delta=values[i] ? Math.round(100*(current[i]/values[i]-1)) : null;
        tile[2]=(delta==null ? "" : (delta>0?"+":"")+delta+"% · ")+"Previous "+formats[i](values[i]);
      });
      document.getElementById("controls").append(hint("Compared with "+previous.label));
    }
  }
  document.getElementById("tiles").replaceChildren(...tiles.map(([label, value, note]) =>
    el("div", { class: "tile" }, [el("div", { class: "label", text: label }), copyable(el("div", { class: "value", text: value }), value), el("div", { class: "note", text: note })])));
}

function metricValue(p) {
  if (state.metric === "tokens") return p.totalTokens || 0;
  if (state.metric === "cost") return p.estimatedCost || 0;
  return p.activeSeconds || 0;
}
function metricText(p) {
  if (state.metric === "tokens") return tokens(p.totalTokens);
  if (state.metric === "cost") return cost(p.estimatedCost);
  return duration(p.activeSeconds);
}

function renderBars(period) {
  const root = document.getElementById("bars");
  const rows = (period.projects || []).filter((p) => metricValue(p) > 0).sort((a, b) => metricValue(b) - metricValue(a)).slice(0, 15);
  if (!rows.length) {
    root.replaceChildren(el("div", { class: "empty", text: state.day ? "No project activity that day." : "No project activity in this period." }));
    return;
  }
  const max = Math.max(...rows.map(metricValue));
  const grid = el("div", { class: "bars" });
  for (const p of rows) {
    const fill = el("div", { class: "fill" });
    fill.style.width = Math.max(0.5, (metricValue(p) / max) * 82) + "%";
    fill.style.background = projectColorFor(p);
    const track = el("div", { class: "track" }, [fill, copyable(el("span", { class: "val", text: metricText(p) }), metricText(p))]);
    const name = copyable(el("div", { class: "name", text: p.name, title: p.anonymous ? p.name : p.project || "Activity with no folder" }), p.name);
    hover(track, p.name, projectDetail(p));
    if (desktopEnabled()) {
      const filter = () => {
        workspace.project = projectKey(p);
        state.includeNames = false;
        switchScreen("projects");
      };
      track.addEventListener("click", filter);
      track.style.cursor = "pointer";
      grid.append(action(p.name,filter,"name linkbtn"),track);
    } else grid.append(name,track);
  }
  root.replaceChildren(grid);
}

function renderDaily() {
  const period = basePeriod();
  const card = document.getElementById("daily-card");
  const title = state.metric==="time" && dailyIndex() ? "Project time per day" :
    METRICS.find(([id]) => id === state.metric)[1] + " per day";
  document.getElementById("daily-title").textContent = title;
  const projects = (period.projects || []).filter((p) => (p.days || []).some((d) => metricValue(d) > 0));
  const available = [...new Set(projects.flatMap((p) => p.days.filter((d) => metricValue(d) > 0).map((d) => d.date)))].sort();
  const dates = desktopEnabled() ? available.slice(-180) : available;
  const display = n => state.metric === "time" ? duration(n) : state.metric === "tokens" ? tokens(n) : cost(n);
  if (dates.length < 2) {
    card.hidden = true;
    document.getElementById("daily").replaceChildren();
    document.getElementById("legend").replaceChildren();
    return;
  }
  document.getElementById("daily-hint").textContent = available.length>dates.length ? "Latest 180 active dates · See all dates in History" :
    state.day ? "Select the day again to show the whole period" : "Select a day to see just that day";
  card.hidden = false;
  // Colors follow the project, in the period's order: the top five, then Other.
  const topFive = new Set(period.projects.slice(0,5));
  const leaders = projects.filter(p=>topFive.has(p));
  const rest = projects.filter(p=>!topFive.has(p));
  const series = leaders.map((p) => ({ name: p.name, color: projectColor(period, p), projects: [p] }));
  if (rest.length) series.push({ name: "Other", color: cssVar("--other"), projects: rest });
  for (const s of series) {
    s.daily = new Map();
    for (const project of s.projects) for (const d of new Map([...project.days].reverse().map(d => [d.date,d])).values()) {
      s.daily.set(d.date,(s.daily.get(d.date)||0)+metricValue(d));
    }
  }
  const values = dates.map(date => series.map(s=>s.daily.get(date)||0));
  const max = values.reduce((peak,row)=>Math.max(peak,row.reduce((sum,v)=>sum+v,0)),0);
  if (!Number.isFinite(max) || max<=0) { card.hidden=true; return; }
  const hourStep = state.metric !== "time" ? max / 4 : max > 4 * 3600 ? 3600 * Math.ceil(max / 3600 / 4) : max > 3600 ? 3600 : 900 * Math.ceil(max / 900 / 4) || 900;
  const ceiling = Math.ceil(max / hourStep) * hourStep || hourStep;

  document.getElementById("legend").replaceChildren(...series.map((s) => {
    const swatch = el("i"); swatch.style.background = s.color;
    return el("span", {}, [swatch, document.createTextNode(s.name)]);
  }));

  const width = 1000, height = 260, left = 48, bottom = 26, top = 8;
  const plot = height - bottom - top;
  const slot = (width - left) / dates.length;
  const barWidth = Math.max(4, Math.min(36, slot * 0.6));
  const chart = svg("svg", { viewBox: `0 0 ${width} ${height}`, role: "img", "aria-label": title + ", stacked by project" });
  for (let v = 0, step = 0; v <= ceiling && step < 8; v += hourStep, step++) {
    const y = top + plot - (v / ceiling) * plot;
    chart.append(svg("line", { class: "grid", x1: left, x2: width, y1: y, y2: y }));
    chart.append(svg("text", { x: left - 8, y: y + 4, "text-anchor": "end", text: state.metric === "time" ? axisDuration(v) : display(v) }));
  }
  const labelEvery = Math.ceil(dates.length / 14);
  dates.forEach((date, i) => {
    const x = left + slot * i + (slot - barWidth) / 2;
    let y = top + plot;
    const stack = values[i];
    const group = svg("g", { class: "day" + (state.day && state.day !== date ? " dim" : "") });
    chart.append(group);
    const lastIndex = stack.reduce((last, v, k) => (v > 0 ? k : last), -1);
    stack.forEach((v, k) => {
      if (v <= 0) return;
      const h = Math.max(1, (v / ceiling) * plot);
      y -= h;
      // A 2px surface gap between segments; the top segment gets rounded ends.
      const gap = k === lastIndex ? 0 : 2;
      const segment = Math.max(1, h - gap);
      if (k === lastIndex) {
        const r = Math.min(4, segment, barWidth / 2), peak = y + gap;
        group.append(svg("path", { fill: series[k].color, d: `M${x},${peak + segment}V${peak + r}Q${x},${peak} ${x + r},${peak}H${x + barWidth - r}Q${x + barWidth},${peak} ${x + barWidth},${peak + r}V${peak + segment}Z` }));
      } else {
        group.append(svg("rect", { x, y: y + gap, width: barWidth, height: segment, fill: series[k].color }));
      }
    });
    if (i % labelEvery === 0) chart.append(svg("text", { x: x + barWidth / 2, y: height - 8, "text-anchor": "middle", text: shortDate(date) }));
    const total = stack.reduce((a, b) => a + b, 0);
    const hit = svg("rect", { class: "hit", x: left + slot * i, y: top, width: slot, height: plot, tabindex: "0", role: "button",
      "aria-pressed": String(state.day === date), "aria-label": longDate(date) + ", " + display(total) });
    hit.addEventListener("click", () => { hideTip(); selectDay(date); });
    hit.addEventListener("keydown", (event) => { if (event.key === "Enter" || event.key === " ") { event.preventDefault(); selectDay(date); } });
    hover(hit, shortDate(date) + " · " + display(total), series.map((s, k) => [s.name, stack[k]]).filter(([, v]) => v > 0).map(([name, v]) => name + ": " + display(v)));
    chart.append(hit);
  });
  document.getElementById("daily").replaceChildren(chart);
}

function renderTable(period,colors=colorPeriod()) {
  const root = document.getElementById("table");
  const projects = period.projects || [];
  if (!projects.length) {
    root.replaceChildren(el("div", { class: "empty", text: state.day ? "No project activity that day." : "No project activity in this period." }));
    return;
  }
  const keys = ["name", "activeSeconds", "sessions", "requests", "totalTokens", "estimatedCost"];
  const head = el("tr", {}, ["Project", "Active", "Sessions", "Requests", "Tokens", "Est. cost"].map((label, i) => {
    const key = keys[i], selected = key === state.sort;
    const text = label + (selected ? (state.descending ? " ↓" : " ↑") : "");
    return el("th", { class: i ? "n" : "", "aria-sort": selected ? (state.descending ? "descending" : "ascending") : "none" },
      [el("button", { type: "button", text, onclick: () => {
        state.descending = selected ? !state.descending : i !== 0;
        state.sort = key;
        renderTable(period,colors);
      } })]);
  }));
  const body = el("tbody");
  const number = (text) => copyable(el("td", { class: "n", text }), text);
  const more=populate(sortRows(projects,state.sort,state.descending),p=>{
    const key = p.project === null ? "\u0000unknown" : p.project;
    const open = !p.dayOnly && state.open.has(key);
    const label = el("span", { text: p.name });
    const toggle = p.dayOnly ? el("span", {}, [label]) : el("button", { class: "rowtoggle", type: "button", "aria-expanded": String(open), onclick: () => {
      if (state.open.has(key)) state.open.delete(key); else state.open.add(key);
      renderTable(period,colors);
    } }, [el("span", { class: "chev", text: "\u25B8", "aria-hidden": "true" }), label]);
    copyable(toggle, p.name);
    const swatch = el("span", { class: "swatch" });
    swatch.style.background = projectColorFor(p,colors);
    const agents = (p.agents || []).map((a) => agentName(a.agent) + (!p.dayOnly && a.activeSeconds ? " " + duration(a.activeSeconds) : "")).join(" \u00B7 ");
    const path = p.anonymous ? el("span") : copyable(el("div", { class: "path", text: p.project || "Activity with no folder" }), p.project);
    if (p.project && !p.anonymous) {
      const button = el("button", { class: "iconbtn", type: "button", title: folderLabel(), "aria-label": folderLabel() + ": " + p.name,
        onclick: () => post({ cmd: "open-folder", path: p.project }) });
      button.innerHTML = FOLDER_ICON; // Our own icon, never data.
      path.append(button);
    }
    const cell = el("td", {}, [el("div", {}, [swatch, toggle]), path, el("div", { class: "agents", text: agents })]);
    const requests = p.dayOnly ? "\u2014" : (p.requests || 0) + (p.turns ? " + " + plural(p.turns, "turn") : "");
    body.append(el("tr", {}, [cell,
      number(p.activeSeconds == null ? "Unavailable" : duration(p.activeSeconds)),
      number(p.dayOnly ? "\u2014" : String(p.sessions)),
      number(String(requests)),
      number(tokens(p.totalTokens)),
      number(cost(p.estimatedCost)),
    ]));
    if (open) {
      for (const a of p.agents || []) {
        body.append(el("tr", { class: "detail" }, [
          el("td", { class: "indent", text: agentName(a.agent) }),
          el("td", { class: "n", text: a.activeSeconds==null ? "Unavailable" : duration(a.activeSeconds) }),
          el("td", { class: "n", text: String(a.sessions) }),
          el("td", { class: "n", text: a.agent === "cursor" ? plural(a.turns, "turn") : String(a.requests) }),
          el("td", { class: "n", text: a.agent === "cursor" ? "—" : tokens(a.totalTokens) }),
          el("td", { class: "n", text: cost(a.estimatedCost) }),
        ]));
      }
      for (const m of p.models || []) {
        body.append(el("tr", { class: "detail" }, [
          el("td", { class: "indent", text: "    " + m.model + " (" + agentName(m.agent) + ")" }),
          el("td", { class: "n", text: m.agent === "cursor" && m.activeSeconds!=null ? duration(m.activeSeconds) : "" }),
          el("td", { class: "n", text: String(m.sessions) }),
          el("td", { class: "n", text: m.agent === "cursor" ? plural(m.turns, "turn") : String(m.requests) }),
          el("td", { class: "n", text: m.agent === "cursor" ? "—" : tokens(m.totalTokens) }),
          el("td", { class: "n", text: cost(m.estimatedCost) }),
        ]));
      }
    }
  },"projects");
  root.replaceChildren(el("table", {}, [el("thead", {}, [head]), body]));
  if (more) root.append(more);
}

function renderAgents() {
  const period = basePeriod();
  document.getElementById("agents-hint").textContent = state.day ? "For all of " + period.label.toLowerCase() : "";
  const head = el("tr", {}, ["Agent", "Sessions", "Requests", "Tokens", "From cache", "Est. cost"].map((h, i) => el("th", { class: i ? "n" : "", text: h })));
  const body = el("tbody");
  for (const a of period.agents || []) {
    body.append(el("tr", {}, [
      el("td", { text: a.name }),
      el("td", { class: "n", text: String(a.sessions) }),
      el("td", { class: "n", text: a.agent === "cursor" ? plural(a.turns, "turn") : String(a.requests) }),
      el("td", { class: "n", text: a.agent === "cursor" ? "—" : tokens(a.totalTokens) }),
      el("td", { class: "n", text: a.agent === "cursor" ? "—" : tokens(a.cacheReadTokens) }),
      el("td", { class: "n", text: a.agent === "cursor" ? "—" : cost(a.estimatedCost) }),
    ]));
  }
  document.getElementById("agents").replaceChildren(el("table", {}, [el("thead", {}, [head]), body]));
}

// ---- CSV: one row per project, for the period or day showing -----------------------------------
function csvCell(value) {
  let text = value === null || value === undefined ? "" : String(value);
  // Spreadsheets run cells that start with these as formulas; a project name could.
  if (/^\s*[=+\-@\t\r]/.test(text)) text = "'" + text;
  return /[",\n\r]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
}
// Share an allowlist of values. An exported day has no parent-period breakdowns.
function sharePeriod() {
  const period = currentPeriod();
  const projects = (period.projects || []).map((p,i) => {
    const name = state.includeNames && !DATA.privacy && (!desktopEnabled() || !concealed()) && p.name && !/[\\/\x00-\x1f]/.test(p.name) ? p.name : "Project " + (i+1);
    const days = (p.days || []).map(({date,activeSeconds,totalTokens,estimatedCost}) => ({date,activeSeconds,totalTokens,estimatedCost}));
    return {name, project:"p"+i, anonymous:true, days, dayOnly:!!p.dayOnly,
      activeSeconds:p.activeSeconds, sessions:p.sessions, requests:p.requests, turns:p.turns,
      totalTokens:p.totalTokens, estimatedCost:p.estimatedCost, models:[], agents:[]};
  });
  return {id:period.id, label:state.day || period.label, dayOnly:!!period.dayOnly, projects, agents:[],
    sessions:period.sessions ?? period.agents?.reduce((n,a) => n + (a.sessions || 0), 0), activeSeconds:period.activeSeconds, totalTokens:period.totalTokens, estimatedCost:period.estimatedCost};
}
function csvText() {
  const period = sharePeriod();
  const rows = [["Project", "Period", "Active minutes", "Sessions", "Requests", "Cursor turns", "Tokens", "Estimated cost (USD)"]];
  const label = state.day || period.label;
  for (const p of period.projects || []) {
    rows.push([p.name, label, p.activeSeconds == null ? "" : Math.round(p.activeSeconds / 60),
      p.dayOnly ? "" : p.sessions, p.dayOnly ? "" : p.requests, p.dayOnly ? "" : p.turns || 0, p.totalTokens || 0,
      p.estimatedCost === null || p.estimatedCost === undefined ? "" : p.estimatedCost.toFixed(2)]);
  }
  return rows.map((row) => row.map(csvCell).join(",")).join("\r\n") + "\r\n";
}
function csvName() {
  const now = new Date();
  const stamp = now.getFullYear() + "-" + String(now.getMonth() + 1).padStart(2, "0") + "-" + String(now.getDate()).padStart(2, "0");
  return "barista-usage-" + (state.day || state.period) + "-" + stamp + ".csv";
}
function downloadCsv() {
  const link = el("a", { href: URL.createObjectURL(new Blob([csvText()], { type: "text/csv" })), download: csvName() });
  document.body.append(link); link.click(); link.remove();
}
function exportAs(format) {
  if (format === "csv") post({ cmd: "export", format, filename: csvName(), text: csvText() });
  else post({ cmd: "export", format, period: state.period, selection: sharePeriod(), private: concealed() });
}

function render() {
  if (!DATA) return;
  hideTip();
  const monitor = desktopEnabled() && ["health","limits","agents","sessions","prompts"].includes(workspace.screen);
  rendering = monitor ? {} : basePeriod();
  try {
    const period = monitor ? {} : currentPeriod();
    renderWorkspace(period);
    renderPeriods();
    if (desktopEnabled() && document.documentElement.classList.contains("monitoring")) {
      for (const id of ["tiles","bars","daily","table","agents","legend"]) document.getElementById(id).replaceChildren();
      document.getElementById("daily-card").hidden = true;
      renderFooter();
      return;
    }
    renderTiles(period);
    renderBars(period);
    renderDaily();
    if (!desktopEnabled() || ["projects","history"].includes(workspace.screen)) renderTable(period);
    else document.getElementById("table").replaceChildren();
    renderAgents();
    renderFooter();
  } finally { rendering = null; }
}
function renderFooter() {
  const generated = new Date(DATA.generatedAt);
  document.querySelector("h1").textContent = desktopEnabled() ? "Barista" : "Usage report";
  document.getElementById("generated").textContent = "From agent logs on this computer \u00B7 " + generated.toLocaleString();
  const lines = [
    DATA.estimateNote || "",
    "Active time joins agent activity in a project with gaps of up to 15 minutes; it includes time you spend replying, and a single tool running over 15 minutes without output leaves a gap. Projects are grouped by Git repository, so worktrees count with their main checkout.",
    EMBEDDED ? "Updated " + generated.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" }) + ". Right-click a number or name to copy it." : "Made by Barista. Nothing in this report was uploaded anywhere.",
  ];
  document.getElementById("footer").replaceChildren(...lines.map((text) => el("p", { text })));
}

// New data from Barista: redraw, keeping the period, day, measure, and open rows.
function receive(message) {
  if (!message || typeof message !== "object") return;
  if (message.type === "data" && message.report && Array.isArray(message.report.periods) && message.report.periods.length) {
    const first = !DATA;
    const refocus = focusedControl();
    const oldPrivacy = !!(DATA?.privacy || DATA?.desktop?.privacy);
    const cleared = !first && DATA.desktop?.prompts !== message.report.desktop?.prompts;
    DATA = message.report;
    if (cleared && !(promptLog.rows && promptLog.revision === message.report.desktop?.prompts)) Object.assign(promptLog,{rows:null,loading:false});
    if (oldPrivacy !== !!(DATA.privacy || DATA.desktop?.privacy)) {
      workspace.project = ""; state.open.clear(); state.includeNames = false;
    }
    if (DATA.privacy || DATA.desktop?.privacy) {
      state.includeNames = false;
      if (workspace.model) workspace.model = "";
      forgetPrompts();
      hideTip();
    }
    if (first) {
      document.querySelector("main").hidden = false;
      document.getElementById("loading").hidden = true;
    }
    if (!DATA.periods.some((p) => p.id === state.period)) {
      state.period = DATA.periods.some((p) => p.id === message.period) ? message.period : DATA.periods[0].id;
    }
    const scroll = window.scrollY;
    // A privacy change must redraw everything, including open filters.
    refreshing = oldPrivacy === !!(DATA.privacy || DATA.desktop?.privacy) && !(cleared && workspace.screen === "prompts");
    try { render(); } finally { refreshing = false; }
    refocus?.();
    window.scrollTo(0, scroll);
  } else if (message.type === "prompts") {
    if (DATA) receivePrompts(message);
  } else if (message.type === "period") {
    if (DATA) setPeriod(message.id, true); else state.period = message.id;
  } else if (message.type === "view") {
    setView(message.id);
  } else if (message.type === "exporting") {
    if (message.on && !DATA) return;
    printing = message.on ? sharePeriod() : null;
    document.documentElement.classList.toggle("exporting", !!message.on);
    if (DATA) render();
    // Barista captures (PDF, image) only after this layout has been drawn.
    // Two frames, or half a second if frames are paused (a minimized window), whichever is first.
    if (message.on) {
      let sent = false;
      const ready = () => { if (!sent) { sent = true; post({ cmd: "exporting-ready" }); } };
      requestAnimationFrame(() => requestAnimationFrame(ready));
      setTimeout(ready, 500);
    }
  } else if (message.type === "export-csv") {
    if (DATA) exportAs("csv");
  } else if (message.type === "copied") {
    showToast("Copied");
  } else if (message.type === "saved") {
    showToast(String(message.text || "Saved"));
  }
}
window.barista = { receive };
window.addEventListener("beforeprint", () => { if (DATA && !printing) { printing = sharePeriod(); render(); } });
window.addEventListener("afterprint", () => {
  if (!document.documentElement.classList.contains("exporting")) { printing = null; render(); }
});

if (EMBEDDED) {
  document.documentElement.dataset.view = state.view;
  // Barista's menu, not the browser's: copy what's under the pointer, if anything.
  document.addEventListener("contextmenu", (event) => {
    event.preventDefault();
    const target = event.target.closest && event.target.closest("[data-copy]");
    if (target) post({ cmd: "copy", text: target.dataset.copy });
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && state.day) { event.preventDefault(); selectDay(null); }
  });
  if (WIN_HOST) WIN_HOST.addEventListener("message", (event) => receive(event.data));
  if (DATA) { state.period = DATA.periods.some((p) => p.id === DATA.initialPeriod) ? DATA.initialPeriod : DATA.periods[0].id; render(); }
  else document.querySelector("main").hidden = true;
  post({ cmd: "ready" });
} else if (!DATA || !Array.isArray(DATA.periods) || !DATA.periods.length) {
  document.getElementById("loading").hidden = true;
  document.querySelector("main").replaceChildren(el("div", { class: "empty", text: "This page is filled in by Barista. Run: barista report" }));
} else {
  document.getElementById("loading").hidden = true;
  state.period = DATA.periods.some((p) => p.id === DATA.initialPeriod) ? DATA.initialPeriod : DATA.periods[0].id;
  render();
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && state.day) { event.preventDefault(); selectDay(null); }
  });
}
window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", render);
</script>
</body>
</html>
"""#

    /// The template filled in with `report` (docs/USAGE.md, "Visual report").
    public static func page(report: [String: Any], initialPeriod: String) -> String {
        var object = report
        object["initialPeriod"] = initialPeriod
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("null".utf8)
        let json = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "&", with: "\\u0026")
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
        return html.replacingOccurrences(of: "/*BARISTA_REPORT_DATA*/null", with: json)
    }

    /// `usage-report.html` in Barista's data folder.
    public static var defaultURL: URL { UsageLocations.dataDirectory.appendingPathComponent("usage-report.html") }

    /// Reads the logs, then writes the report for every period (atomically) to `url`.
    @discardableResult
    public static func write(initialPeriod: UsagePeriod = .week, to url: URL = defaultURL) throws -> URL {
        let report = UsageStore.report(periods: UsagePeriod.allCases)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(page(report: report.jsonObject, initialPeriod: initialPeriod.rawValue).utf8).write(to: url, options: .atomic)
        return url
    }
}
