import mermaid from 'mermaid'
window.renderPreview=async source=>{
  mermaid.initialize({startOnLoad:false,securityLevel:'strict',suppressErrorRendering:true,
    theme:matchMedia('(prefers-color-scheme:dark)').matches?'dark':'default'})
  const {svg,bindFunctions}=await mermaid.render('diagram',source)
  const root=document.getElementById('root')
  root.innerHTML=svg
  bindFunctions?.(root)
}
