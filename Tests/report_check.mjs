import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const template = readFileSync(new URL("../Sources/BaristaCore/ReportTemplate.swift", import.meta.url), "utf8");
const script = template.split("<script>")[1].split("</script>")[0];
const context = vm.createContext({
  window: { addEventListener() {}, matchMedia: () => ({ addEventListener() {} }) },
  document: { getElementById: () => ({}), querySelector: () => ({replaceChildren(){}}),
    createElement: () => ({}), addEventListener() {} }
});
const evaluate = source => vm.runInContext(source, context);
evaluate(script);
assert.equal(evaluate('modelTitle("claude-opus-5-5")'), "Claude Opus 5.5");
assert.equal(evaluate('modelTitle("gpt-5.4-mini")'), "GPT-5.4 Mini");
assert.equal(evaluate('modelTitle("other-id")'), "other-id");
const project = {
  project: "/Users/fixture/secret", name: "secret", totalTokens: 73, requests: 17,
  activeSeconds: 110, models: [{model:"sensitive"}], agents:[{name:"other-day"}],
  days: [{date:"2026-12-08",totalTokens:8,activeSeconds:61},
    {date:"2026-12-09",totalTokens:65,activeSeconds:49}]
};
const data = {periods:[{id:"week",label:"Week",projects:[project,{...project,project:"/other/secret"}]},
  {id:"month",label:"month",projects:[{name:"other-period"}]}], limits:[{plan:"private"}]};
evaluate("DATA = "+JSON.stringify(data)+"; state.period='week'; state.day='2026-12-08';");
const csv = evaluate("csvText()");
assert.doesNotMatch(csv, /fixture|secret|Users|other|12-09/);
assert.match(csv, /Project 1/);
assert.match(csv, /Project 2/);
const selected = evaluate("JSON.stringify(sharePeriod())");
assert.doesNotMatch(selected, /secret|Users|private|other|12-09|sensitive/);
assert.equal(JSON.parse(selected).totalTokens,16);
assert.match(evaluate("state.includeNames=true;csvText()"), /secret/);
assert.doesNotMatch(evaluate("csvText()"), /Users/);
assert.match(evaluate('csvCell("  =2+2")'), /^'/);
assert.equal(evaluate('state.metric="tokens"; metricValue({totalTokens:123,activeSeconds:4})'),123);
console.log("PASS report selection, anonymous labels, safe CSV and metric switching");

const desktop = {
  sessions:[{title:"hidden command",source:"agent",startedAt:"2026-12-01T01:00:00Z"}],
  capacity:{agents:2}, agents:[{name:"private connection",hooks:"ready"}],
  health:{cores:8,memory:{availableBytes:32000000000}}
};
const mixed = {
  ...project, models:[
    {agent:"codex",model:"small",totalTokens:8,estimatedCost:0.1,sessions:1},
    {agent:"claude",model:"large",totalTokens:65,estimatedCost:null,sessions:2}
  ],
  agents:[{agent:"codex",name:"Codex",totalTokens:8,sessions:1,estimatedCost:0.1},
    {agent:"claude",name:"Claude Code",totalTokens:65,estimatedCost:null,sessions:2}]
};
const fixture = {desktop,generatedAt:"2026-12-09T18:30:00Z",periods:[
  {id:"week",label:"Week",projects:[mixed],agents:mixed.agents},
  {id:"all",label:"All",projects:[mixed],agents:mixed.agents}
]};
evaluate("DATA = "+JSON.stringify(fixture)+";state.day=null;state.includeNames=false");
assert.equal(evaluate("desktopEnabled()"),true);
assert.equal(evaluate("workspace.agent='codex';currentPeriod().totalTokens"),8);
assert.doesNotMatch(evaluate("csvText()"),/secret|Users|hidden|private|65|12-09/);
assert.equal(evaluate("workspace.agent='';workspace.model='large';currentPeriod().estimatedCost"),null);
assert.equal(evaluate("currentPeriod().projects[0].models.length"),1);
assert.equal(evaluate("workspace.model='';workspace.start='2026-12-09';currentPeriod().totalTokens"),65);
assert.doesNotMatch(evaluate("JSON.stringify(sharePeriod())"),/secret|Users|hidden|private|12-08|small|large/);
assert.equal(evaluate("workspace.start='';workspace.private=true;state.includeNames=true;basePeriod().projects[0].name"),"Project 1");
assert.doesNotMatch(evaluate("JSON.stringify(basePeriod())+csvText()"),/secret|Users|fixture|small|large/);
evaluate("workspace.private=false;workspace.screen='usage';receivePrompts({rows:[{agent:'claude',date:'2026-12-09T10:00:00Z',project:'garden',text:'Water the ferns'},{agent:'grok',date:'2026-12-09T09:00:00Z',project:null,text:'Sort seeds'},{agent:'codex'}],more:true})");
assert.equal(evaluate("matchingPrompts().length"),2);
assert.equal(evaluate("promptLog.search='GARDEN';matchingPrompts().length"),1);
assert.equal(evaluate("promptLog.search='';promptLog.agent='grok';matchingPrompts()[0].text"),"Sort seeds");
assert.equal(evaluate("agentName('grok')"),"Grok Build");
assert.doesNotMatch(evaluate("state.includeNames=true;JSON.stringify(sharePeriod())+csvText()+JSON.stringify(DATA)"),/ferns|seeds|garden/);
assert.equal(evaluate("workspace.private=true;receivePrompts({rows:[{agent:'claude',text:'Water the ferns'}]});promptLog.rows"),null);
console.log("PASS prompts: search, agent filter, absent from exports and dropped in privacy mode");
assert.equal(evaluate("printing=sharePeriod();desktopEnabled()"),false);
assert.doesNotMatch(evaluate("JSON.stringify(currentPeriod())"),/secret|hidden|private|cores|fixture/);
assert.equal(evaluate("printing=null;delete DATA.desktop;desktopEnabled()"),false);
assert.equal(evaluate("basePeriod().projects[0].name"),"secret");
console.log("PASS desktop filters, unknown prices, forced privacy, print and standalone isolation");

const indexed = structuredClone(fixture);
indexed.periods[1].projects = [0,1].map(i=>({...mixed,project:"p"+i,anonymous:true}));
indexed.desktop.index = {
  today:"2026-12-09", starts:{today:"2026-12-09",week:"2026-12-07",month:"2026-12-01",all:null},
  models:["small","large"], rows:[
    [0,"2026-12-01","codex",0,0,5,3,0,0,1,0,0.10],
    [0,"2026-12-08","codex",0,0,7,3,0,0,1,0,0.20],
    [0,"2026-12-09","codex",0,0,8,3,0,0,1,0,0.25],
    [1,"2026-12-08","claude",1,1,15,4,0,0,1,0,null]
  ],
  runs:[[0,"2026-12-08","codex",100,250],[1,"2026-12-08","claude",200,300]]
};
evaluate("DATA="+JSON.stringify(indexed)+"; clearSelection();workspace.private=false");
assert.equal(evaluate("basePeriod().activeSeconds"),200);
assert.equal(evaluate("basePeriod().sessions"),2);
assert.equal(evaluate("workspace.range='yesterday';basePeriod().totalTokens"),29);
assert.equal(evaluate("workspace.range='7';basePeriod().totalTokens"),40);
assert.equal(evaluate("previousPeriod().totalTokens"),8);
assert.equal(evaluate("workspace.range='30';basePeriod().totalTokens"),48);
assert.equal(evaluate("workspace.range='90';workspace.agent='codex';basePeriod().sessions"),1);
assert.equal(evaluate("workspace.model='small';workspace.start='2026-12-08';workspace.end='2026-12-08';currentPeriod().totalTokens"),10);
assert.equal(evaluate("currentPeriod().activeSeconds"),null);
assert.equal(evaluate("rowsForModels(currentPeriod())[0].estimatedCost"),0.2);
assert.equal(evaluate("workspace.project=projectKey(currentPeriod().projects[0]);currentPeriod().projects[0].anonymous"),true);
assert.equal(evaluate("workspace.private=true; workspace.model=''; workspace.project=projectKey(identity(DATA.periods[1].projects[0])); currentPeriod().totalTokens"),10);
assert.doesNotMatch(evaluate("JSON.stringify(sharePeriod())+csvText()"),/small|large|secret|12-01|12-09/);
assert.equal(evaluate("workspace.agent='';workspace.project='';workspace.private=false;state.day='2026-12-08';currentPeriod().projects[0].anonymous"),true);
evaluate("workspace.private=true;state.day=null;clearSelection();workspace.project=projectKey(identity(DATA.periods[1].projects[1]));");
const chosen = evaluate("basePeriod().totalTokens");
evaluate("DATA.periods[1].projects.reverse();DATA.desktop.index.rows.forEach(r=>r[0]=1-r[0]);DATA.desktop.index.runs.forEach(r=>r[0]=1-r[0])");
assert.equal(evaluate("basePeriod().totalTokens"),chosen);
evaluate(`clearSelection();workspace.private=false;state.period="all";{
  const midnight=new Date(2026,11,9).getTime()/1000;
  DATA.desktop.index.runs=[[0,"2026-12-08","codex",midnight-300,midnight-300],[1,"2026-12-09","claude",midnight+300,midnight+300]];
}`);
assert.equal(evaluate("basePeriod().activeSeconds"),600);
assert.equal(evaluate("JSON.stringify(basePeriod().days.filter(d=>d.activeSeconds).map(d=>[d.date,d.activeSeconds]))"),'[["2026-12-08",300],["2026-12-09",300]]');
assert.equal(evaluate("workspace.start=workspace.end='2026-12-08';basePeriod().activeSeconds"),300);
evaluate("clearSelection();DATA.desktop.prompts=2;promptLog.rows=null;receivePrompts({revision:1,rows:[{agent:'grok',text:'Cleared'}]})");
assert.equal(evaluate("promptLog.rows"),null);
// A reply from before the clear can arrive after the newer one, and before the dashboard refreshes.
evaluate("DATA.desktop.prompts=2;receivePrompts({revision:3,rows:[]});receivePrompts({revision:2,rows:[{agent:'grok',text:'Cleared'}]})");
assert.equal(evaluate("promptLog.rows.length"),0);
evaluate("globalThis.asked=0;loadPrompts=()=>{asked++;promptLog.loading=true};promptLog.rows=null;receivePrompts({type:'prompts',failed:true})");
assert.equal(evaluate("asked"),0);
assert.equal(evaluate("promptLog.failed&&!promptLog.loading"),true);
console.log("PASS stable anonymous filters, activity across midnight and cleared prompts");
console.log("PASS portable ranges, comparison, overlap, session counting, redacted filters and day detail");
