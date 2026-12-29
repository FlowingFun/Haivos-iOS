import {compile} from 'vega-lite'
import {View,parse} from 'vega'
import {expressionInterpreter} from 'vega-interpreter'
window.renderPreview=async (source,kind)=>{
  const spec=JSON.parse(source)
  const runtime=parse(kind==='vega'?spec:compile(spec).spec,null,{ast:true})
  await new View(runtime,{renderer:'svg',expr:expressionInterpreter}).initialize('#root').hover().runAsync()
}
