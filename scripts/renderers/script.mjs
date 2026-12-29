import React from 'react'
import * as ReactDOM from 'react-dom/client'
import {transform} from 'sucrase'

window.renderPreview = (source,kind) => {
  const transforms = ['imports']
  if (kind==='tsx' || kind==='ts') transforms.push('typescript')
  if (kind!=='ts') transforms.push('jsx')
  const compiled=transform(source,{transforms,production:true}).code
  const modules={'react':React, 'react-dom/client':ReactDOM, 'react-dom':ReactDOM}
  window.React=React
  window.ReactDOM=ReactDOM
  window.require=name=>{
    if (!Object.hasOwn(modules,name)) throw Error('离线预览未提供模块 '+name)
    return modules[name]
  }
  window.exports={}
  window.module={exports:window.exports}
  const script=document.createElement('script')
  script.textContent='(function(){\n'+compiled+'\n;return typeof App==="function"?App:null})()'
  script.textContent='window.__app='+script.textContent
  document.body.append(script)
  const entry=window.module.exports.default ?? window.__app
  const root=document.getElementById('root')
  if (entry && root && !root.hasChildNodes() && !source.includes('createRoot(')) {
    ReactDOM.createRoot(root).render(React.createElement(entry))
  }
}
