import Foundation
extension String { var trimmed: String {trimmingCharacters(in:.whitespacesAndNewlines)} }
func asset(_ name:String)->String { try! String(contentsOfFile:"Haivos/Assets.xcassets/"+name+".dataset/"+name+".txt",encoding:.utf8) }
func save(_ name:String,_ html:String){try! html.write(toFile:CommandLine.arguments[1]+"/"+name+".html",atomically:true,encoding:.utf8)}
save("formula",ReplyFormula.document(runtime:asset("FormulaKit")))
let tests:[(PreviewLanguage,String)] = [
 (.html,#"<button onclick="this.textContent='Hi'">Go</button><script>fetch('https://example.org/test').catch(()=>{});try{parent.document.title='bad'}catch{document.body.dataset.isolated=1}</script>"#),
 (.svg,#"<svg xmlns="http://www.w3.org/2000/svg"><circle r="5" /></svg>"#),
 (.css,".btn { color:red }"),
 (.js,"console.log('Hello 👋 </script>')"),
 (.tsx,"import React,{useState} from 'react'; export default function App(){const [n,s]=useState<number>(0);return <button onClick={()=>s(n+1)}>Count {n}</button>}"),
 (.ts,"const x:number = 2; console.log(x + 4)"),
 (.mermaid,"graph TD\nA-->B"),
 (.vegaLite,#"{"data":{"values":[{"x":2},{"x":3}]},"mark":"bar","encoding":{"y":{"field":"x","type":"quantitative"}}}"#)]
for (type,source) in tests {save(type.rawValue,type.document(code:source,runtime:type.asset.map(asset) ?? ""))}
