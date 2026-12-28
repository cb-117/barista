// node Tests/report_daily_check.mjs
// Add --benchmark <base-commit> to compare with a prior template. Use node --jitless
// for an interpreter-only run. Timings exclude fixture creation, SVG and layout.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const path = "Sources/BaristaCore/ReportTemplate.swift";

function prepare(source) {
  const script = source.split("<script>")[1].split("</script>")[0];
  new Function(script); // Check the entire embedded script parses.
  const start = script.indexOf("function renderDaily()");
  const end = script.indexOf("  const hourStep", start);
  assert(start >= 0 && end > start);
  const colors = script.match(/const SERIES = .*;/)[0] + "\n" +
    script.match(/function projectColor\(period, project\) \{[^]*?\n\}/)[0];
  // Run the real chart preparation up to the axis calculation, with DOM and CSS stubs.
  return new Function("periodData", `
    "use strict";
    const state = { metric: "time" }, card = {}, hint = { replaceChildren() {} };
    const document = { getElementById: id => id === "daily-card" ? card : hint };
    const METRICS = [["time", "Time"]], metricValue = d => d.activeSeconds || 0;
    const dailyIndex = () => null, desktopEnabled = () => false;
    const basePeriod = () => periodData, cssVar = name => name;
    ${colors}
    ${script.slice(start, end)}
      return { dates, values, max, legend: series.map(s => [s.name, s.color]) };
    }
    return { chart: renderDaily(), hidden: card.hidden };
  `);
}

const current = prepare(readFileSync(root + path, "utf8"));
const project = (name, ...days) => ({ name, days: days.map(([date, activeSeconds]) => ({ date, activeSeconds })) });
const a = "2026-01-01", b = "2026-01-02", c = "2026-01-03";
for (const period of [{}, { projects: [{}] }, { projects: [project("one", [a, 2], [b, 0])] }]) {
  assert.deepEqual(current(period), { chart: undefined, hidden: true });
}
assert.deepEqual(current({ projects: [
  {}, project("two", [c, 4], [a, 2], [c, 9]), {}, {}, project("five", [a, 3]),
  project("six", [b, 0], [b, 1], [c, 7]), project("seven", [c, 8], ["unused", 0]),
] }), {
  hidden: false,
  chart: {
    dates: [a, b, c], values: [[2, 3, 0], [0, 0, 0], [4, 0, 15]], max: 19,
    legend: [["two", "--s2"], ["five", "--s5"], ["Other", "--other"]],
  },
});
console.log("Daily chart checks passed");

function fixture(count, span, stride) {
  return { projects: Array.from({ length: count }, (_, i) => {
    const days = [];
    for (let j = i % stride; j < span; j += stride) {
      const date = new Date(1700000000000 + j * 86400000).toISOString().slice(0, 10);
      days.push({ date, activeSeconds: 30 });
    }
    return { name: String(i), days };
  }) };
}

function median(run, period, batch) {
  const samples = [];
  for (let i = 0; i < 3; i++) {
    const start = performance.now();
    for (let j = 0; j < batch; j++) run(period);
    samples.push((performance.now() - start) / batch);
  }
  return samples.sort((a, b) => a - b)[1];
}

if (process.argv[2] === "--benchmark") {
  const base = process.argv[3];
  assert(base, "Supply a baseline git revision");
  const previous = prepare(execFileSync("git", ["show", base + ":" + path], { cwd: root, encoding: "utf8" }));
  console.log(process.version, process.execArgv, "baseline", base);
  for (const [count, span, stride, batch] of [[10, 30, 1, 100], [100, 730, 30, 1], [100, 730, 1, 1], [500, 730, 1, 1]]) {
    const period = fixture(count, span, stride);
    assert.deepEqual(current(period), previous(period)); // Also warms up both versions.
    const before = median(previous, period, batch);
    const after = median(current, period, batch);
    console.log(`${count}x${span} stride ${stride}: ${before.toFixed(3)} -> ${after.toFixed(3)} ms (${(before / after).toFixed(1)}x)`);
  }
}
