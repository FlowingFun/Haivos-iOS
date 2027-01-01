import Foundation

// Adapted from haivos/web/src/components/ui/visualize/shell.ts. The trusted
// shell owns the DOM. Only an isolated worker receives the supplied script.
extension AnswerWidget.Program {
    func document() -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: ["html": html, "script": script]) else { return "" }
        let payload = data.base64EncodedString()
        let shell = #"""
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' blob:; style-src 'unsafe-inline'; worker-src blob:; base-uri 'none'; form-action 'none'">
        <style>
        \#(Palette.embeddedStyle)
        body{background:var(--paper);margin:12px;font:15px/1.6 system-ui,sans-serif;overflow-wrap:anywhere;accent-color:var(--accent)}
        main{display:grid;gap:14px;padding:6px} label{display:flex;flex-wrap:wrap;align-items:center;gap:12px}
        input,select,button{font:inherit;max-width:100%;min-width:0;box-sizing:border-box}
        input[type=range]{flex:1} button,select,input[type=number]{border:1px solid var(--line);border-radius:16px;color:inherit;background:var(--panel);padding:8px 12px;min-height:44px}
        button{cursor:pointer;background:var(--accent);color:var(--paper)}output{font-size:1.35em;font-weight:600;color:var(--accent)} svg{width:100%;max-height:420px}
        </style></head><body><main></main><script>
        "use strict";
        const root=document.querySelector("main"), ids=new Map(), controls=new Map();

        const check=ok=>{if(!ok)throw Error("invalid")};
        const geometry="x y x1 y1 x2 y2 cx cy r rx ry width height stroke-width".split(" ");
        let url, worker, timer, frame, state={}, current="", busy=false, pending=false;
        function fail(){clearTimeout(timer);worker?.terminate();root.textContent="无法运行交互预览"}
        window.onerror=fail;
        function build(html){
          const template=document.createElement("template");
          template.innerHTML=html;
          const all=template.content.querySelectorAll("*");
          check(all.length>0 && all.length<=240);
          for(const el of all){
            const name=el.localName;
            check("div span p strong label output button input select option svg g line rect circle path polyline polygon text".split(" ").includes(name));
            for(const a of el.attributes){
              const k=a.name,v=a.value;
              if(k==="id"){
                check(/^[a-zA-Z][\w-]{0,39}$/.test(v)&&!ids.has(v));
                ids.set(v,el);
              }else if(el instanceof SVGElement){
                if(["fill","stroke"].includes(k))check(/^(#[0-9a-f]{3,8}|[a-z]{1,20})$/i.test(v));
                else if(["d","points","viewBox"].includes(k))check(/^[\d .,eE+MmLlHhVvCcSsQqTtAaZz-]+$/.test(v));
                else check(geometry.includes(k)&&Number.isFinite(+v)&&Math.abs(+v)<100000);
              }else check(["type","min","max","step","value","checked","selected","for","aria-label"].includes(k));
            }
            if(["input","select","button"].includes(name)){
              check(el.id && (name!=="input" || ["number","checkbox","range"].includes(el.type)));
              controls.set(el.id,el);
            }
          }
          root.replaceChildren(template.content);
        }
        function compute(){
          if(busy){pending=true;return}
          const values=Object.create(null);
          for(const [key,el] of controls){
            if(el.localName!=="button")values[key]=el.type==="checkbox"?el.checked:el.localName==="select"?el.value:Number(el.value);
          }
          const changed=current;
          busy=true;
          timer=setTimeout(fail,1500);
          worker=new Worker(url);
          worker.onerror=fail;
          worker.onmessage=({data})=>{
            worker.terminate();
            check(busy && typeof data==="string" && data.length<=16384);
            const result=JSON.parse(data);
            for(const [id,text] of Object.entries(result.text??{})){
              const el=ids.get(id);
              check(["output","span","text"].includes(el?.localName)&&!el.childElementCount);
              el.textContent=String(text);
            }
            for(const [id,attrs] of Object.entries(result.attrs??{})){
              const el=ids.get(id);
              check(el instanceof SVGElement);
              for(const [key,value] of Object.entries(attrs)){
                check(geometry.includes(key)&&Number.isFinite(value)&&Math.abs(value)<100000);
                el.setAttribute(key,String(value));
              }
            }
            state=result.state??state;
            check(typeof state==="object"&&!Array.isArray(state));
            const saved=JSON.stringify({values,state});
            check(new TextEncoder().encode(saved).length<=8192);

            clearTimeout(timer);busy=false;
            if(pending){pending=false;compute()}
          };
          worker.postMessage({values,changed,state});
        }
        function start(data){
          build(data.html);
          for(const [key,el] of controls){
            el.addEventListener(el.localName==="button"?"click":"input",()=>{
              current=key;
              if(frame)cancelAnimationFrame(frame);
              if(el.type==="range")frame=requestAnimationFrame(compute);
              else compute();
            });
          }
          const code='"use strict";self.onmessage=({data})=>postMessage(JSON.stringify(render(data.values,data.changed,data.state)));function render(values,changed,state){\n'+data.script+'\n}';
          url=URL.createObjectURL(new Blob([code],{type:"text/javascript"}));
          window.onpagehide=()=>{worker?.terminate();URL.revokeObjectURL(url)};
          compute();
        }
        start(JSON.parse(new TextDecoder().decode(Uint8Array.from(atob("\#(payload)"),c=>c.charCodeAt(0)))));
        </script>
        """#
        let attribute = shell.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>:root{color-scheme:light dark}iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style>
        <iframe title="交互预览" sandbox="allow-scripts" referrerpolicy="no-referrer" srcdoc="\(attribute)"></iframe>
        """
    }
}
