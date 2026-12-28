// From the repository root on a Mac, with the Swift build folder present:
// swiftc -parse-as-library Tests/ReportDesktopChecks.swift -o .build/report-checks && .build/report-checks
// Exercise the portable report in a nonpersistent WebKit view with synthetic data only.
import Foundation
import AppKit
import WebKit

@main struct ReportDesktopChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let text = try String(contentsOfFile: "Sources/BaristaCore/ReportTemplate.swift", encoding: .utf8)
        let base = text.components(separatedBy: "#\"\"\"\n")[1].components(separatedBy: "\n\"\"\"#")[0]
        let json = #"""
        {"desktop":{
           "sessions":[{"title":"hidden task","source":"agent","startedAt":"2026-12-09T19:00:00Z","progress":0.5}],
           "awake":true,"health":{"cores":4,"memory":{"usedBytes":3200000000,"totalBytes":16000000000}},
           "agents":[{"name":"Claude Code","hooks":true,"mcp":false}],"capacity":{"agents":3}
         },
         "generatedAt":"2026-12-09T19:00:00Z",
         "limits":[{"name":"Claude","available":true,"windows":[{"label":"Weekly","usedPercent":72}]}],
         "periods":[{"id":"week","label":"This week","activeSeconds":6300,"totalTokens":81000,"estimatedCost":21,
           "agents":[{"agent":"codex","name":"Codex","sessions":2}],
           "projects":[{"project":"/private/workspace","name":"workspace","totalTokens":81000,"estimatedCost":21,
             "sessions":2,"activeSeconds":6300,
             "days":[{"date":"2026-12-08","totalTokens":75000,"activeSeconds":6200},
                     {"date":"2026-12-09","totalTokens":6000,"activeSeconds":100}],
             "models":[{"model":"sensitive","agent":"codex","totalTokens":81000}]}]}]}
        """#
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .init(x: 0, y: 0, width: 900, height: 780), configuration: configuration)
        let window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = web
        web.loadHTMLString(base.replacingOccurrences(of: "/*BARISTA_REPORT_DATA*/null", with: json), baseURL: nil)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("typeof switchScreen === 'function'")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let script = #"""
        (() => {
          const check=(condition,message)=>{if(!condition)throw Error(message)};
          check(document.querySelector("[aria-current=page]")?.innerText==="Dashboard","dashboard");
          const pages=[];
          for(const [id,title] of SCREENS) {
            switchScreen(id);
            check(document.querySelector("[aria-current=page]")?.innerText===title,"screen "+id);
            pages.push(id);
          }
          switchScreen("history");
          document.querySelector("#overview thead button").click();
          check(document.querySelector("#overview thead th").getAttribute("aria-sort")==="ascending","sort");

          document.querySelector("#overview tbody button").click();
          check(state.day==="2026-12-08","day filter");
          receive({type:"exporting",on:true});
          check(!document.querySelector("main").innerText.match(/private|workspace|hidden task|sensitive|Dec 9/),"export leak");
          receive({type:"exporting",on:false});
          switchScreen("sessions");
          check(document.querySelector("main").innerText.includes("hidden task"),"restore");
          document.querySelector("#navigation [aria-pressed]").click();
          check(!document.querySelector("main").innerText.match(/private|workspace|hidden task|sensitive/),"privacy");
          openCommands();
          check(document.getElementById("commands").open,"palette");
          document.getElementById("commands").close();
          switchScreen("dashboard");
          document.querySelector("#navigation [aria-pressed]").click();
          const index = {today:"2026-12-09",starts:{week:"2026-12-07",all:null},models:["sensitive"],runs:[],
            rows:[[0,"2026-12-01","codex",0,0,5,0,0,0,1,0,1],
                  [0,"2026-12-08","codex",0,0,10,0,0,0,1,0,2],
                  [0,"2026-12-09","codex",0,0,30,0,0,0,1,0,4]]};
          const data={...DATA,desktop:{...DATA.desktop,index},
            periods:[DATA.periods[0],{...DATA.periods[0],id:"all",label:"All",
              projects:[{project:"p0",name:"workspace",anonymous:true}]}]};
          receive({type:"data",report:data});
          switchScreen("projects");
          const press = (selector,text)=>Array.from(document.querySelectorAll(selector+" button")).find(b=>b.innerText===text).click();
          press("#periods","7 days");
          press("#controls","Compare previous");
          check(document.querySelector("#tiles").innerText.includes("Previous 5"),"comparison");
          const pick = label=>{
            const menu=document.querySelector('select[aria-label="'+label+'"]');
            menu.selectedIndex=1;
            menu.dispatchEvent(new Event("change"));
          };
          pick("All projects");
          pick("All models");
          press("#periods","Yesterday");
          check(currentPeriod().totalTokens===10 && workspace.model==="sensitive","rolling filter");
          check(!document.querySelector("#table .iconbtn") && !document.querySelector("#table [data-copy=p0]"),"opaque project");
          receive({type:"data",report:{...data,privacy:true}});
          check(!workspace.project && !workspace.model && !document.querySelector("main").innerText.includes("workspace"),"host privacy");
          const rows=Array.from({length:102},(_,i)=>({name:String(i),totalTokens:i}));
          const table=matrix(rows,[["name","Name"],["totalTokens","Tokens"]]);
          check(table.querySelectorAll("tbody tr").length===100,"bounded table");
          table.querySelector("button.linkbtn").click();
          check(table.querySelectorAll("tbody tr").length===102,"more rows");
          return pages.join(" ");
        })()
        """#
        do {
            let pages = try await web.evaluateJavaScript(script) as? String
            precondition(pages == "dashboard sessions agents usage limits spend models projects history health")
            print("PASS desktop pages, sorting, filters, redaction, print and command palette")
        } catch {
            print(error)
            exit(1)
        }
    }
}
